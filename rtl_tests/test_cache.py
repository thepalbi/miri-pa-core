import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge

VERILOG_SOURCES = "cache.sv"
TOPMODEL = "cache"

# Default cache parameters: num_sets=2, words_per_block=4
# Address layout for the defaults:
#   tag[11:5] | index[4] | word[3:2] | byte[1:0]
BLOCK_BASE = 0x100
DATA_WORD_SIZE = 32
WORDS = [0x11111111, 0x22222222, 0x33333333, 0x44444444]
BLOCK_DATA = sum(word << (DATA_WORD_SIZE * i) for i, word in enumerate(WORDS))


class SlaveMemory:
    """Single valid/ready-pair slave memory.

    The cache holds mem_req_valid (and rw/addr/data) until mem_res_ready is
    sampled high.  On the handshake edge, a read returns mem_res_data and a
    write commits mem_req_data.
    """

    def __init__(self, dut, read_latency=5, write_latency=5, initial=None):
        self.dut = dut
        self.read_latency = read_latency
        self.write_latency = write_latency
        self.mem = {} if initial is None else dict(initial)
        self.requests = []
        self.responses = []
        self._task = None

    def start(self):
        self.dut.mem_res_ready.value = 0
        self.dut.mem_res_data.value = 0
        self._task = cocotb.start_soon(self._run())

    async def _run(self):
        dut = self.dut
        state = "IDLE"
        wait = 0
        pending = None  # (rw, addr, write_data)
        cycle = 0

        while True:
            await FallingEdge(dut.clk)
            cycle += 1

            if int(dut.rst.value):
                state = "IDLE"
                wait = 0
                pending = None
                dut.mem_res_ready.value = 0
                dut.mem_res_data.value = 0
                continue

            valid = int(dut.mem_req_valid.value)
            rw = int(dut.mem_req_rw.value)
            addr = int(dut.mem_req_addr.value)
            write_data = int(dut.mem_req_data.value)

            if state == "RESPOND":
                # Ready was driven high during the previous cycle, so the
                # cache sampled the handshake at the rising edge just before
                # this falling edge.
                prev_rw, prev_addr, prev_data = pending
                if prev_rw:
                    self.mem[prev_addr] = prev_data
                self.responses.append(
                    {
                        "cycle": cycle,
                        "rw": prev_rw,
                        "addr": prev_addr,
                        "data": prev_data,
                    }
                )
                pending = None
                state = "IDLE"
                # Fall through: a new request may already be presented in
                # this cycle (e.g. the read immediately after a write-back).

            if state == "IDLE":
                if valid:
                    pending = (rw, addr, write_data)
                    self.requests.append(
                        {
                            "cycle": cycle,
                            "rw": rw,
                            "addr": addr,
                            "data": write_data,
                        }
                    )
                    latency = self.write_latency if rw else self.read_latency
                    wait = latency - 1
                    state = "RESPOND" if wait == 0 else "WAIT"
            elif state == "WAIT":
                wait -= 1
                if wait == 0:
                    state = "RESPOND"

            if state == "RESPOND":
                pending_rw, pending_addr, _ = pending
                read_data = 0 if pending_rw else self.mem.get(pending_addr, 0)
                dut.mem_res_ready.value = 1
                dut.mem_res_data.value = read_data
            else:
                dut.mem_res_ready.value = 0
                dut.mem_res_data.value = 0


async def cpu_read(dut, addr, memory, timeout_cycles=40):
    """Issue one CPU read request and wait for the cache response.

    Returns (res_data, cycles) where cycles counts falling-edge samples after
    the request is presented.  A single-cycle hit is seen as cycles == 2:
    one cycle in COMPARE_TAG and the next cycle in REQ_READY.
    """
    await RisingEdge(dut.clk)
    dut.req_rw.value = 0
    dut.req_addr.value = addr
    dut.req_data.value = 0
    dut.req_valid.value = 1

    # Let the cache accept req_valid on the next rising edge.
    await RisingEdge(dut.clk)

    try:
        # Keep req_addr stable until the response is observed.
        for cycles in range(1, timeout_cycles):
            if int(dut.res_ready.value):
                return int(dut.res_data.value), cycles
            await RisingEdge(dut.clk)

        raise AssertionError(
            f"timeout waiting for res_ready on read addr=0x{addr:03x}; "
            f"memory requests seen: {memory.requests}"
        )
    finally:
        dut.req_valid.value = 0


@cocotb.test()
async def test_miss_then_hit_in_block(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())

    dut.rst.value = 1
    dut.req_rw.value = 0
    dut.req_valid.value = 0
    dut.req_addr.value = 0
    dut.req_data.value = 0

    memory = SlaveMemory(
        dut,
        read_latency=5,
        write_latency=5,
        initial={BLOCK_BASE: BLOCK_DATA},
    )
    memory.start()

    await FallingEdge(dut.clk)
    await FallingEdge(dut.clk)
    dut.rst.value = 0

    # First read: miss, so the cache must issue one block read to memory.
    data0, miss_cycles = await cpu_read(dut, BLOCK_BASE, memory, timeout_cycles=40)
    dut._log.info(
        "first read (addr=0x%03x) returned 0x%08x after %d cycles",
        BLOCK_BASE,
        data0,
        miss_cycles,
    )

    read_requests = [r for r in memory.requests if r["rw"] == 0]
    assert len(read_requests) == 1, (
        f"expected exactly one memory read request for the miss, got {memory.requests}"
    )
    assert read_requests[0]["addr"] == BLOCK_BASE, (
        f"expected memory read at block address 0x{BLOCK_BASE:03x}, "
        f"got 0x{read_requests[0]['addr']:03x}"
    )
    assert data0 == WORDS[0], (
        f"expected first read data 0x{WORDS[0]:08x}, got 0x{data0:08x}"
    )

    # Second read: different word in the same block should be a single-cycle hit.
    request_count_before_hit = len(memory.requests)
    word_index = 2
    addr1 = BLOCK_BASE + 4 * word_index
    data1, hit_cycles = await cpu_read(dut, addr1, memory, timeout_cycles=20)
    dut._log.info(
        "second read (addr=0x%03x) returned 0x%08x after %d cycles",
        addr1,
        data1,
        hit_cycles,
    )

    assert len(memory.requests) == request_count_before_hit, (
        "expected no downstream memory request on a cache hit, got "
        f"{memory.requests[request_count_before_hit:]}"
    )
    assert data1 == WORDS[word_index], (
        f"expected second read data 0x{WORDS[word_index]:08x}, got 0x{data1:08x}"
    )
    assert hit_cycles == 2, (
        "expected single-cycle hit (response after COMPARE_TAG -> REQ_READY), "
        f"got response after {hit_cycles} falling-edge samples"
    )
