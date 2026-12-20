import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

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
            await FallingEdge(dut.clk)
            self.cycle += 1

            if int(dut.rst.value):
                self._reset_fsm()
            else:
                self._fsm_step()

            await RisingEdge(dut.clk)
            # Apply registered outputs just after the clock edge so the DUT
            # sees them on the next rising edge.
            await Timer(1, unit="ns")
            dut.mem_res_ready.value = self.ready_out
            dut.mem_res_data.value = self.resp_data_out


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
