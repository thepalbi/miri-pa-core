import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

from common import ready_valid_access

VERILOG_SOURCES = "cache.sv"
TOPMODEL = "cache"

# Default cache parameters: num_sets=2, words_per_block=4
# Address layout for the defaults:
#   tag[11:5] | index[4] | word[3:2] | byte[1:0]
BLOCK_BASE = 0x100
BLOCK_A = BLOCK_BASE
BLOCK_B = 0x120  # same set as BLOCK_A (index=0), different tag
BLOCK_C = 0x140  # same set as BLOCK_A (index=0), different tag
DATA_WORD_SIZE = 32
WORDS_PER_BLOCK = 4
BYTES_PER_WORD = 4
BLOCK_BYTES = WORDS_PER_BLOCK * BYTES_PER_WORD
WORDS = [0x11111111, 0x22222222, 0x33333333, 0x44444444]
B_WORDS = [0x55555555, 0x66666666, 0x77777777, 0x88888888]
C_WORDS = [0x99999999, 0xAAAAAAAA, 0xBBBBBBBB, 0xCCCCCCCC]
HIT_CYCLES = 1  # single-cycle hit: response combinational in request cycle


def pack_block(words):
    return sum(word << (DATA_WORD_SIZE * i) for i, word in enumerate(words))


def pack_block_with_word(words, word_index, new_value):
    return sum(
        (new_value if i == word_index else word) << (DATA_WORD_SIZE * i)
        for i, word in enumerate(words)
    )


BLOCK_DATA = pack_block(WORDS)


class SlaveMemory:
    """Single valid/ready-pair slave memory modeled as a rising-edge FSM.

    The cache holds mem_req_valid (and rw/addr/data) until mem_res_ready is
    sampled high.  On the handshake edge, a read returns mem_res_data and a
    write commits mem_req_data.

    The FSM samples the cache outputs on rising edges (pre-edge values, like
    a synchronous slave) and updates its registered outputs just after the
    edge.
    """

    IDLE = 0
    WAIT = 1
    RESPOND = 2

    def __init__(self, dut, read_latency=5, write_latency=5, initial=None):
        self.dut = dut
        self.read_latency = read_latency
        self.write_latency = write_latency
        self.mem = {} if initial is None else dict(initial)
        self.requests = []
        self.responses = []
        self.state = self.IDLE
        self.wait = 0
        self.pending = None  # (rw, addr, write_data)
        self.ready_out = 0
        self.resp_data_out = 0
        self.cycle = 0
        self._task = None

    def start(self):
        self.dut.mem_res_ready.value = 0
        self.dut.mem_res_data.value = 0
        self._task = cocotb.start_soon(self._run())

    def _reset_fsm(self):
        self.state = self.IDLE
        self.wait = 0
        self.pending = None
        self.ready_out = 0
        self.resp_data_out = 0

    def _accept_request(self, rw, addr, write_data):
        self.pending = (rw, addr, write_data)
        self.requests.append(
            {
                "cycle": self.cycle,
                "rw": rw,
                "addr": addr,
                "data": write_data,
            }
        )
        latency = self.write_latency if rw else self.read_latency
        self.wait = latency - 1
        self.state = self.RESPOND if self.wait == 0 else self.WAIT

    def _fsm_step(self):
        dut = self.dut
        valid = int(dut.mem_req_valid.value)
        rw = int(dut.mem_req_rw.value)
        addr = int(dut.mem_req_addr.value)
        write_data = int(dut.mem_req_data.value)

        if self.state == self.IDLE:
            # IDLE: ready low; start serving a request when valid is seen.
            self.ready_out = 0
            self.resp_data_out = 0
            if valid:
                self._accept_request(rw, addr, write_data)

        elif self.state == self.WAIT:
            # WAIT: count down the read/write latency.
            self.ready_out = 0
            self.resp_data_out = 0
            self.wait -= 1
            if self.wait == 0:
                self.state = self.RESPOND

        elif self.state == self.RESPOND:
            if self.pending is None:
                raise ValueError(
                    "SlaveMemory is in RESPOND state, pending should not be None"
                )
            pend_rw, pend_addr, pend_data = self.pending
            if pend_rw:
                self.mem[pend_addr] = pend_data
            else:
                self.resp_data_out = self.mem.get(pend_addr, 0)
            self.responses.append(
                {
                    "cycle": self.cycle,
                    "rw": pend_rw,
                    "addr": pend_addr,
                    "data": pend_data,
                }
            )
            self.pending = None
            self.ready_out = 1
            self.state = self.IDLE

    async def _run(self):
        dut = self.dut
        while True:
            self.cycle += 1
            # Awaiting for rising edge + delta, allowing model to see valid in same cycle,
            # and move states
            await RisingEdge(dut.clk)
            await Timer(1, unit="ns")

            if int(dut.rst.value):
                self._reset_fsm()
            else:
                self._fsm_step()

            dut.mem_res_ready.value = self.ready_out
            dut.mem_res_data.value = self.resp_data_out


def block_address(addr):
    return addr & ~(BLOCK_BYTES - 1)


class CacheTB:
    """Small harness around the cache CPU port and SlaveMemory."""

    def __init__(self, dut, read_latency=5, write_latency=5, initial_memory=None):
        self.dut = dut
        self.memory = SlaveMemory(
            dut,
            read_latency=read_latency,
            write_latency=write_latency,
            initial=initial_memory,
        )

    async def start(self):
        dut = self.dut
        cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())

        dut.rst.value = 1
        dut.req_rw.value = 0
        dut.req_valid.value = 0
        dut.req_addr.value = 0
        dut.req_data.value = 0

        self.memory.start()
        await FallingEdge(dut.clk)
        await FallingEdge(dut.clk)
        dut.rst.value = 0

    async def access(self, rw, addr, data=0, timeout_cycles=40):
        """Issue one CPU access and return (res_data, response_cycles)."""
        dut = self.dut
        try:
            return await ready_valid_access(
                clk=dut.clk,
                req_valid=dut.req_valid,
                req_rw=dut.req_rw,
                req_addr=dut.req_addr,
                req_data=dut.req_data,
                res_ready=dut.res_ready,
                res_data=dut.res_data,
                rw=rw,
                addr=addr,
                data=data,
                timeout_cycles=timeout_cycles,
            )
        except AssertionError as exc:
            raise AssertionError(
                f"{exc}; memory requests seen: {self.memory.requests}"
            ) from exc

    def check_memory_requests(self, new_requests, expected):
        """Check a sequence of (rw, addr, [data]) memory transactions."""
        assert len(new_requests) == len(expected), (
            f"expected memory requests {expected}, got {new_requests}"
        )
        for req, exp in zip(new_requests, expected):
            exp_rw, exp_addr = exp[0], exp[1]
            exp_data = exp[2] if len(exp) > 2 else None
            assert req["rw"] == exp_rw, (
                f"expected memory request rw={exp_rw}, got {req}"
            )
            assert req["addr"] == exp_addr, (
                f"expected memory request addr=0x{exp_addr:03x}, got {req}"
            )
            if exp_data is not None:
                assert req["data"] == exp_data, (
                    f"expected memory write data 0x{exp_data:032x}, "
                    f"got 0x{req['data']:032x}"
                )

    def check_memory(self, addr, expected_data):
        actual = self.memory.mem.get(addr, 0)
        assert actual == expected_data, (
            f"memory[0x{addr:03x}]: expected 0x{expected_data:032x}, "
            f"got 0x{actual:032x}"
        )

    def check_access_cycles(self, kind, addr, cycles, expect_hit):
        if expect_hit:
            assert cycles == HIT_CYCLES, (
                f"expected single-cycle {kind} hit at 0x{addr:03x} "
                f"(response in {HIT_CYCLES} cycles), got {cycles}"
            )
        else:
            assert cycles > HIT_CYCLES, (
                f"expected {kind} miss at 0x{addr:03x} to take more than "
                f"{HIT_CYCLES} cycles, got {cycles}"
            )

    async def read(
        self,
        addr,
        *,
        expect_hit,
        expected_data=None,
        expected_memory=None,
        timeout_cycles=40,
    ):
        before = len(self.memory.requests)
        data, cycles = await self.access(0, addr, timeout_cycles=timeout_cycles)
        new_requests = self.memory.requests[before:]

        self.check_access_cycles("read", addr, cycles, expect_hit)
        if expect_hit:
            assert not new_requests, (
                f"expected read hit at 0x{addr:03x} with no memory traffic, "
                f"got {new_requests}"
            )
        else:
            expected = (
                expected_memory
                if expected_memory is not None
                else [(0, block_address(addr), None)]
            )
            self.check_memory_requests(new_requests, expected)

        if expected_data is not None:
            assert data == expected_data, (
                f"read addr=0x{addr:03x}: expected 0x{expected_data:08x}, "
                f"got 0x{data:08x}"
            )

        self.dut._log.info(
            "read %s addr=0x%03x -> 0x%08x (%d cycles)",
            "hit" if expect_hit else "miss",
            addr,
            data,
            cycles,
        )
        return data, cycles

    async def write(
        self,
        addr,
        data,
        *,
        expect_hit,
        expected_memory=None,
        timeout_cycles=40,
    ):
        before = len(self.memory.requests)
        _, cycles = await self.access(1, addr, data, timeout_cycles=timeout_cycles)
        new_requests = self.memory.requests[before:]

        self.check_access_cycles("write", addr, cycles, expect_hit)
        if expect_hit:
            assert not new_requests, (
                f"expected write hit at 0x{addr:03x} with no memory traffic, "
                f"got {new_requests}"
            )
        else:
            expected = (
                expected_memory
                if expected_memory is not None
                else [(0, block_address(addr), None)]
            )
            self.check_memory_requests(new_requests, expected)

        self.dut._log.info(
            "write %s addr=0x%03x data=0x%08x (%d cycles)",
            "hit" if expect_hit else "miss",
            addr,
            data,
            cycles,
        )
        return cycles


@cocotb.test()
async def test_miss_then_hit_in_block(dut):
    tb = CacheTB(dut, initial_memory={BLOCK_BASE: BLOCK_DATA})
    await tb.start()

    # Read miss: fills the block from memory.
    await tb.read(BLOCK_BASE, expect_hit=False, expected_data=WORDS[0])

    # Read hit: another word in the same block, no memory traffic.
    await tb.read(BLOCK_BASE + BYTES_PER_WORD * 2, expect_hit=True, expected_data=WORDS[2])


@cocotb.test()
async def test_miss_then_back_to_back_hits_in_block(dut):
    tb = CacheTB(dut, initial_memory={BLOCK_BASE: BLOCK_DATA})
    await tb.start()

    addresses = [BLOCK_BASE + BYTES_PER_WORD * i for i in range(WORDS_PER_BLOCK)]
    before = len(tb.memory.requests)

    # Present the first request, then issue the next request on the cycle
    # immediately after each response handshake: req_valid stays high and the
    # address changes with no idle/bubble cycle between accesses.
    await FallingEdge(dut.clk)
    dut.req_valid.value = 1
    dut.req_rw.value = 0
    dut.req_data.value = 0
    dut.req_addr.value = addresses[0]

    received_data = []
    response_cycles = []
    req_idx = 0
    cycle = 0

    while req_idx < len(addresses):
        await RisingEdge(dut.clk)
        cycle += 1

        if int(dut.res_ready.value):
            received_data.append(int(dut.res_data.value))
            response_cycles.append(cycle)
            req_idx += 1

            if req_idx < len(addresses):
                # Next request must be visible for the very next rising edge.
                await FallingEdge(dut.clk)
                dut.req_addr.value = addresses[req_idx]

        assert cycle < 100, (
            f"timeout waiting for response at addr=0x{addresses[req_idx]:03x}; "
            f"got {len(received_data)} responses, response cycles={response_cycles}"
        )

    await FallingEdge(dut.clk)
    dut.req_valid.value = 0

    new_requests = tb.memory.requests[before:]
    tb.check_memory_requests(new_requests, [(0, block_address(BLOCK_BASE), None)])

    assert received_data == WORDS, (
        f"unexpected data for miss-then-hit sequence: "
        f"expected {[hex(w) for w in WORDS]}, "
        f"got {[hex(w) for w in received_data]}"
    )

    gaps = [b - a for a, b in zip(response_cycles, response_cycles[1:])]
    assert all(gap == 1 for gap in gaps), (
        f"expected miss response followed by three back-to-back single-cycle "
        f"hit responses (gaps all 1), got response cycles={response_cycles}, "
        f"gaps={gaps}"
    )


@cocotb.test()
async def test_read_miss_read_hit_write_hit(dut):
    tb = CacheTB(dut, initial_memory={BLOCK_BASE: BLOCK_DATA})
    await tb.start()

    # Fill the block with a read miss.
    await tb.read(BLOCK_BASE, expect_hit=False, expected_data=WORDS[0])

    # Hit on a different word of the same block.
    await tb.read(BLOCK_BASE + BYTES_PER_WORD * 2, expect_hit=True, expected_data=WORDS[2])

    # Write hit on word 1; must complete in a single cycle with no memory traffic.
    new_word = 0xDEADBEEF
    await tb.write(BLOCK_BASE + BYTES_PER_WORD * 1, new_word, expect_hit=True)

    # Read back the written word and an untouched word to verify the write hit.
    await tb.read(BLOCK_BASE + BYTES_PER_WORD * 1, expect_hit=True, expected_data=new_word)
    await tb.read(BLOCK_BASE + BYTES_PER_WORD * 3, expect_hit=True, expected_data=WORDS[3])


@cocotb.test()
async def test_write_miss(dut):
    tb = CacheTB(dut, initial_memory={BLOCK_A: BLOCK_DATA})
    await tb.start()

    new_word = 0xDEADBEEF
    await tb.write(BLOCK_A + BYTES_PER_WORD * 1, new_word, expect_hit=False)

    # Write-allocate: readback is a single-cycle hit with the written data.
    await tb.read(BLOCK_A + BYTES_PER_WORD * 1, expect_hit=True, expected_data=new_word)
    await tb.read(BLOCK_A + BYTES_PER_WORD * 2, expect_hit=True, expected_data=WORDS[2])


@cocotb.test()
async def test_write_miss_write_miss_writeback(dut):
    initial_memory = {
        BLOCK_A: pack_block(WORDS),
        BLOCK_B: pack_block(B_WORDS),
        BLOCK_C: pack_block(C_WORDS),
    }
    tb = CacheTB(dut, initial_memory=initial_memory)
    await tb.start()

    a_new = 0xDEADBEEF
    b_new = 0xCAFEBABE
    c_new = 0x12345678

    # Fill way 0 (dirty) with block A.
    await tb.write(BLOCK_A + BYTES_PER_WORD * 1, a_new, expect_hit=False)

    # Fill way 1 (dirty) with block B; way 0 becomes the LRU victim.
    await tb.write(BLOCK_B + BYTES_PER_WORD * 2, b_new, expect_hit=False)

    # Write miss on block C evicts dirty block A: write back A, then read C.
    expected_a_block = pack_block_with_word(WORDS, 1, a_new)
    await tb.write(
        BLOCK_C + BYTES_PER_WORD * 3,
        c_new,
        expect_hit=False,
        expected_memory=[
            (1, BLOCK_A, expected_a_block),
            (0, BLOCK_C, None),
        ],
    )
    tb.check_memory(BLOCK_A, expected_a_block)

    # B and C are now resident and clean/dirty hits respectively.
    await tb.read(BLOCK_C + BYTES_PER_WORD * 3, expect_hit=True, expected_data=c_new)
    await tb.read(BLOCK_B + BYTES_PER_WORD * 2, expect_hit=True, expected_data=b_new)


@cocotb.test()
async def test_write_miss_read_miss_writeback(dut):
    initial_memory = {
        BLOCK_A: pack_block(WORDS),
        BLOCK_B: pack_block(B_WORDS),
        BLOCK_C: pack_block(C_WORDS),
    }
    tb = CacheTB(dut, initial_memory=initial_memory)
    await tb.start()

    a_new = 0xDEADBEEF

    # Write miss on block A makes way 0 dirty.
    await tb.write(BLOCK_A + BYTES_PER_WORD * 1, a_new, expect_hit=False)

    # Read miss on block B fills way 1 and makes way 0 the LRU victim.
    await tb.read(BLOCK_B + BYTES_PER_WORD * 0, expect_hit=False, expected_data=B_WORDS[0])

    # Read miss on block C evicts dirty block A: write back A, then read C.
    expected_a_block = pack_block_with_word(WORDS, 1, a_new)
    await tb.read(
        BLOCK_C + BYTES_PER_WORD * 2,
        expect_hit=False,
        expected_data=C_WORDS[2],
        expected_memory=[
            (1, BLOCK_A, expected_a_block),
            (0, BLOCK_C, None),
        ],
    )
    tb.check_memory(BLOCK_A, expected_a_block)

    # B and C are both resident and hit without memory traffic.
    await tb.read(BLOCK_B + BYTES_PER_WORD * 0, expect_hit=True, expected_data=B_WORDS[0])
    await tb.read(BLOCK_C + BYTES_PER_WORD * 2, expect_hit=True, expected_data=C_WORDS[2])
