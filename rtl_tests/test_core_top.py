from pathlib import Path

import cocotb
from test_programs import run_program

VERILOG_SOURCES = "core_top.sv decoder.sv alu.sv register_file.sv memory.sv pc_reg.sv"
TOPMODEL = "core_top"

TB_ROOT = Path(__file__).resolve().parent
PROGRAMS = TB_ROOT / "test_programs"


@cocotb.test()
async def test_beq_taken(dut):
    await run_program(
        dut,
        PROGRAMS / "test_beq_taken.S",
        cycles=40,
    )


@cocotb.test()
async def test_looped_program(dut):
    await run_program(dut, PROGRAMS / "looped_sum.S", cycles=160)


@cocotb.test()
async def test_addi(dut):
    await run_program(
        dut,
        """
        addi x1, x0, 5
        addi x2, x1, 7
        """,
        cycles=30,
    )

    assert dut.rf.regs[1].value == 5
    assert dut.rf.regs[2].value == 12


@cocotb.test()
async def test_dmem_preload(dut):
    await run_program(
        dut,
        """
        # !dmem[0x10] = 40
        # !dmem[0x14] = 2

        li   x5, 0x10
        lw   x6, 0(x5)
        lw   x7, 4(x5)
        add  x28, x6, x7

        # ?rf[28] == 42
        # ?dmem[0x10] == 40
        """,
        cycles=40,
    )


def discover_tests_under_path(path: Path) -> list[Path]:
    paths = []
    for p in path.glob("*.S"):
        if p.is_file():
            paths.append(p)
    return paths


@cocotb.test()
@cocotb.parametrize(
    case=[
        cocotb.Param(p, name=p.stem)
        for p in discover_tests_under_path(PROGRAMS / "test_forwardings")
    ],
)
async def test_pipeline_forwardings(dut, case: Path):
    await run_program(dut, case, cycles=160)
