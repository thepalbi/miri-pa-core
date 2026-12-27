import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge

from common import ready_valid_access

VERILOG_SOURCES = "memory.sv"
TOPMODEL = "memory_bank"

# Default memory_bank parameters.
ADDR_SIZE = 12
DATA_SIZE = 32
READ_LATENCY = 5
WRITE_LATENCY = 5
BYTES_PER_WORD = DATA_SIZE // 8

# Small word values exercised across several addresses.
test_words = [
    0x0A,
    0x0B,
    0x0C,
    0x0D,
    0x0E,
    0x0F,
    0x1F,
    0xFF,
]


class MemoryTB:
    """Harness around the memory_bank ready/valid request/response port."""

    def __init__(self, dut):
        self.dut = dut

    async def start(self):
        dut = self.dut
        cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())

        dut.rst.value = 1
        dut.mem_req_rw_i.value = 0
        dut.mem_req_valid_i.value = 0
        dut.mem_req_addr_i.value = 0
        dut.mem_req_data_i.value = 0

        await FallingEdge(dut.clk)
        await FallingEdge(dut.clk)
        dut.rst.value = 0

    async def access(self, rw, addr, data=0, timeout_cycles=40):
        dut = self.dut
        return await ready_valid_access(
            clk=dut.clk,
            req_valid=dut.mem_req_valid_i,
            req_rw=dut.mem_req_rw_i,
            req_addr=dut.mem_req_addr_i,
            req_data=dut.mem_req_data_i,
            res_ready=dut.mem_res_ready_o,
            res_data=dut.mem_res_data_o,
            rw=rw,
            addr=addr,
            data=data,
            timeout_cycles=timeout_cycles,
        )

    async def write(self, addr, data, timeout_cycles=40):
        _, cycles = await self.access(1, addr, data, timeout_cycles=timeout_cycles)
        self.dut._log.info(
            "write addr=0x%03x data=0x%08x (%d cycles)", addr, data, cycles
        )
        return cycles

    async def read(self, addr, expected=None, timeout_cycles=40):
        data, cycles = await self.access(0, addr, timeout_cycles=timeout_cycles)
        if expected is not None:
            assert data == expected, (
                f"read addr=0x{addr:03x}: expected 0x{expected:08x}, "
                f"got 0x{data:08x}"
            )
        self.dut._log.info(
            "read addr=0x%03x -> 0x%08x (%d cycles)", addr, data, cycles
        )
        return data, cycles


@cocotb.test()
async def test_write_then_read(dut):
    tb = MemoryTB(dut)
    await tb.start()

    dut._log.info("about to write all these words: %s", test_words)

    for i, word in enumerate(test_words):
        await tb.write(BYTES_PER_WORD * i, word)

    for i, word in enumerate(test_words):
        await tb.read(BYTES_PER_WORD * i, expected=word)


@cocotb.test()
async def test_write_read_back_to_back(dut):
    """Write and read the same address in consecutive transactions."""
    tb = MemoryTB(dut)
    await tb.start()

    for i, word in enumerate(test_words):
        addr = BYTES_PER_WORD * i
        await tb.write(addr, word)
        await tb.read(addr, expected=word)


@cocotb.test()
async def test_overwrite(dut):
    tb = MemoryTB(dut)
    await tb.start()

    addr = 0x20
    await tb.write(addr, 0xDEADBEEF)
    await tb.write(addr, 0xCAFEBABE)
    await tb.read(addr, expected=0xCAFEBABE)


@cocotb.test()
async def test_high_addresses(dut):
    """Addresses with the top address bit set catch sign-extension bugs."""
    tb = MemoryTB(dut)
    await tb.start()

    for addr, word in [(0x800, 0x11223344), (0xFFC, 0xA5A5A5A5)]:
        await tb.write(addr, word)
        await tb.read(addr, expected=word)


@cocotb.test()
async def test_reset_clears_memory(dut):
    tb = MemoryTB(dut)
    await tb.start()

    addr = 0x10
    await tb.write(addr, 0xDEADBEEF)
    await tb.read(addr, expected=0xDEADBEEF)

    dut.rst.value = 1
    await FallingEdge(dut.clk)
    dut.rst.value = 0

    await tb.read(addr, expected=0)


@cocotb.test()
async def test_write_latency(dut):
    tb = MemoryTB(dut)
    await tb.start()

    cycles = await tb.write(0x00, 0x12345678)
    assert cycles >= WRITE_LATENCY, (
        f"write response arrived after {cycles} cycles; expected at least "
        f"{WRITE_LATENCY}"
    )
