`timescale 1ns / 1ps

`include "constants.sv"

module core_top (
    input logic clk,
    input logic rst,
    input logic run
);

    // ## SIGNALS

    // General control signals
    logic [`DATA_WORD_SIZE-1:0] ir;
    logic [`DATA_ADDR_SIZE-1:0] f_ir_pc;

    // Register file signals
    // read
    logic [4:0]                 rf_raddr_a;
    logic [4:0]                 rf_raddr_b;
    logic [`DATA_WORD_SIZE-1:0] rf_rdata_a;
    logic [`DATA_WORD_SIZE-1:0] rf_rdata_b;
    // write
    logic                       rf_wen;
    logic [4:0]                 rf_waddr;
    logic [`DATA_WORD_SIZE-1:0] rf_wdata;

    // Instruction cache signals
    logic                       l1i_req_rw;
    logic                       l1i_req_valid;
    logic                       l1i_res_ready;
    logic [`DATA_ADDR_SIZE-1:0] l1i_req_addr;
    logic [`DATA_WORD_SIZE-1:0] l1i_req_data;
    logic [`DATA_WORD_SIZE-1:0] l1i_res_data;

    // Instruction cache to memory interface
    logic                                             l1i_mem_req_rw;
    logic                                             l1i_mem_req_valid;
    logic                                             l1i_mem_res_ready;
    logic [`DATA_ADDR_SIZE-1:0]                       l1i_mem_req_addr;
    logic [(`DATA_WORD_SIZE*`L1_WORDS_PER_BLOCK)-1:0] l1i_mem_req_data;
    logic [(`DATA_WORD_SIZE*`L1_WORDS_PER_BLOCK)-1:0] l1i_mem_res_data;

    // Data cache signals
    logic                       l1d_req_rw;
    logic                       l1d_req_valid;
    logic                       l1d_res_ready;
    logic [`DATA_ADDR_SIZE-1:0] l1d_req_addr;
    logic [`DATA_WORD_SIZE-1:0] l1d_req_data;
    logic [`DATA_WORD_SIZE-1:0] l1d_res_data;

    // Data cache to memory interface
    logic                                             l1d_mem_req_rw;
    logic                                             l1d_mem_req_valid;
    logic                                             l1d_mem_res_ready;
    logic [`DATA_ADDR_SIZE-1:0]                       l1d_mem_req_addr;
    logic [(`DATA_WORD_SIZE*`L1_WORDS_PER_BLOCK)-1:0] l1d_mem_req_data;
    logic [(`DATA_WORD_SIZE*`L1_WORDS_PER_BLOCK)-1:0] l1d_mem_res_data;

    // Arbiter to memory interface
    logic                                             mem_req_rw;
    logic                                             mem_req_valid;
    logic                                             mem_res_ready;
    logic [`DATA_ADDR_SIZE-1:0]                       mem_req_addr;
    logic [(`DATA_WORD_SIZE*`L1_WORDS_PER_BLOCK)-1:0] mem_req_data;
    logic [(`DATA_WORD_SIZE*`L1_WORDS_PER_BLOCK)-1:0] mem_res_data;

    // D-stage signals
    logic [4:0]                 d_rf_waddr_d;
    logic [`DATA_WORD_SIZE-1:0] d_rs1_data;
    logic [`DATA_WORD_SIZE-1:0] d_rs2_data;
    logic                       d_aluin_b_is_imm;
    logic [`DATA_WORD_SIZE-1:0] d_imm;
    logic [`DATA_ADDR_SIZE-1:0] d_pc;
    logic [`DATA_ADDR_SIZE-1:0] d_pc_tgt;
    logic [6:0]                 d_opcode;
    logic [2:0]                 d_funct3;
    logic [6:0]                 d_funct7;
    logic                       d_writes_rd;
    logic                       d_is_store;
    logic                       d_is_load;
    logic                       d_is_jal;
    logic                       d_fwd_aluout_rs1;
    logic                       d_fwd_aluout_rs2;
    logic                       d_fwd_rfwdata_rs1;
    logic                       d_fwd_rfwdata_rs2;

    // Hazard signals
    logic f_wait;
    logic m_wait;
    logic hzd_stall_f;
    logic hzd_stall_d;
    logic hzd_stall_a;
    logic hzd_stall_m;
    logic hzd_nop_d;
    logic hzd_nop_f;
    logic hzd_redirect_pc;

    // A-stage signals
    logic [`DATA_WORD_SIZE-1:0] a_aluout;
    logic [`DATA_WORD_SIZE-1:0] a_rs2_data;
    logic                       a_is_store;
    logic                       a_is_load;
    logic                       a_writes_rd;
    logic [4:0]                 a_rf_waddr_d;
    logic [`DATA_ADDR_SIZE-1:0] a_pc;
    logic                       a_btaken;
    logic [`DATA_ADDR_SIZE-1:0] a_pc_tgt;
    logic                       a_is_jal;

    // M-stage signals
    logic [`DATA_WORD_SIZE-1:0] m_dmem_rdata;
    logic                       m_is_load;
    logic                       m_writes_rd;
    logic [`DATA_WORD_SIZE-1:0] m_aluout;
    logic [4:0]                 m_rf_waddr_d;
    logic [`DATA_ADDR_SIZE-1:0] m_pc;
    logic [`DATA_ADDR_SIZE-1:0] wb_pc;

    // ## modules
    // ### common

    cache #(
        .num_sets        (`L1_NUM_SETS),
        .words_per_block (`L1_WORDS_PER_BLOCK)
    ) l1i (
        .clk           (clk),
        .rst           (rst),

        .req_rw        (l1i_req_rw),
        .req_valid     (l1i_req_valid),
        .res_ready     (l1i_res_ready),
        .req_addr      (l1i_req_addr),
        .req_data      (l1i_req_data),
        .res_data      (l1i_res_data),

        .mem_req_rw    (l1i_mem_req_rw),
        .mem_req_valid (l1i_mem_req_valid),
        .mem_res_ready (l1i_mem_res_ready),
        .mem_req_addr  (l1i_mem_req_addr),
        .mem_req_data  (l1i_mem_req_data),
        .mem_res_data  (l1i_mem_res_data)
    );

    cache #(
        .num_sets        (`L1_NUM_SETS),
        .words_per_block (`L1_WORDS_PER_BLOCK)
    ) l1d (
        .clk           (clk),
        .rst           (rst),

        .req_rw        (l1d_req_rw),
        .req_valid     (l1d_req_valid),
        .res_ready     (l1d_res_ready),
        .req_addr      (l1d_req_addr),
        .req_data      (l1d_req_data),
        .res_data      (l1d_res_data),

        .mem_req_rw    (l1d_mem_req_rw),
        .mem_req_valid (l1d_mem_req_valid),
        .mem_res_ready (l1d_mem_res_ready),
        .mem_req_addr  (l1d_mem_req_addr),
        .mem_req_data  (l1d_mem_req_data),
        .mem_res_data  (l1d_mem_res_data)
    );

    mem_arbitrer #(
        .mem_data_bus_size (`DATA_WORD_SIZE * `L1_WORDS_PER_BLOCK)
    ) mem_arbitrer (
        .l1d_mem_req_rw    (l1d_mem_req_rw),
        .l1d_mem_req_valid (l1d_mem_req_valid),
        .l1d_mem_req_addr  (l1d_mem_req_addr),
        .l1d_mem_req_data  (l1d_mem_req_data),
        .l1d_mem_res_ready (l1d_mem_res_ready),
        .l1d_mem_res_data  (l1d_mem_res_data),

        .l1i_mem_req_rw    (l1i_mem_req_rw),
        .l1i_mem_req_valid (l1i_mem_req_valid),
        .l1i_mem_req_addr  (l1i_mem_req_addr),
        .l1i_mem_req_data  (l1i_mem_req_data),
        .l1i_mem_res_ready (l1i_mem_res_ready),
        .l1i_mem_res_data  (l1i_mem_res_data),

        .mem_req_rw        (mem_req_rw),
        .mem_req_valid     (mem_req_valid),
        .mem_req_addr      (mem_req_addr),
        .mem_req_data      (mem_req_data),
        .mem_res_ready     (mem_res_ready),
        .mem_res_data      (mem_res_data)
    );

    memory_bank #(
        .addr_size (`DATA_ADDR_SIZE),
        .data_size (`DATA_WORD_SIZE * `L1_WORDS_PER_BLOCK)
    ) mem (
        .clk           (clk),
        .rst           (rst),
        .mem_req_rw    (mem_req_rw),
        .mem_req_valid (mem_req_valid),
        .mem_req_addr  (mem_req_addr),
        .mem_req_data  (mem_req_data),
        .mem_res_ready (mem_res_ready),
        .mem_res_data  (mem_res_data)
    );

    register_file
      rf (
        .clk     (clk),
        .rst     (rst),

        .wen     (rf_wen),
        .waddr_d (rf_waddr),
        .wdata_d (rf_wdata),

        .raddr_a (rf_raddr_a),
        .raddr_b (rf_raddr_b),
        .rdata_a (rf_rdata_a),
        .rdata_b (rf_rdata_b)
    );

    hzd_checker
      hzd_checker (
        .rf_r_rs1        (rf_raddr_a),
        .rf_r_rs2        (rf_raddr_b),
        .d_is_load       (d_is_load),
        .d_rf_waddr_d    (d_rf_waddr_d),
        .a_btaken        (a_btaken),
        .a_is_jal        (a_is_jal),
        .f_wait          (f_wait),
        .m_wait          (m_wait),
        .hzd_stall_f     (hzd_stall_f),
        .hzd_stall_d     (hzd_stall_d),
        .hzd_stall_a     (hzd_stall_a),
        .hzd_stall_m     (hzd_stall_m),
        .hzd_nop_d       (hzd_nop_d),
        .hzd_nop_f       (hzd_nop_f),
        .hzd_redirect_pc (hzd_redirect_pc)
    );

    // ### stages

    f_stage
      f_stage (
        .clk           (clk),
        .rst           (rst),
        .run           (run),
        .stall         (hzd_stall_f),
        .nop           (hzd_nop_f),
        .wen_pc        (hzd_redirect_pc),
        .waddr_pc      (a_pc_tgt),
        .l1i_req_rw    (l1i_req_rw),
        .l1i_req_valid (l1i_req_valid),
        .l1i_res_ready (l1i_res_ready),
        .l1i_req_addr  (l1i_req_addr),
        .l1i_req_data  (l1i_req_data),
        .l1i_res_data  (l1i_res_data),
        .f_wait        (f_wait),
        .f_ir_pc       (f_ir_pc),
        .f_ir          (ir)
    );

    d_stage
      d_stage (
        .clk               (clk),
        .rst               (rst),
        .run               (run),
        .stall             (hzd_stall_d),

        .f_ir_pc           (f_ir_pc),
        .f_ir              (ir),

        .a_is_load         (a_is_load),
        .a_writes_rd       (a_writes_rd),
        .a_rf_waddr_d      (a_rf_waddr_d),

        .m_writes_rd       (m_writes_rd),
        .m_rf_waddr_d      (m_rf_waddr_d),
        .rf_wdata          (rf_wdata),

        .hzd_nop_d         (hzd_nop_d),

        .rf_raddr_a        (rf_raddr_a),
        .rf_raddr_b        (rf_raddr_b),
        .rf_rdata_a        (rf_rdata_a),
        .rf_rdata_b        (rf_rdata_b),

        .d_rf_waddr_d      (d_rf_waddr_d),
        .d_rs1_data        (d_rs1_data),
        .d_rs2_data        (d_rs2_data),
        .d_aluin_b_is_imm  (d_aluin_b_is_imm),
        .d_imm             (d_imm),
        .d_pc              (d_pc),
        .d_pc_tgt          (d_pc_tgt),
        .d_opcode          (d_opcode),
        .d_funct3          (d_funct3),
        .d_funct7          (d_funct7),
        .d_writes_rd       (d_writes_rd),
        .d_is_store        (d_is_store),
        .d_is_load         (d_is_load),
        .d_is_jal          (d_is_jal),
        .d_fwd_aluout_rs1  (d_fwd_aluout_rs1),
        .d_fwd_aluout_rs2  (d_fwd_aluout_rs2),
        .d_fwd_rfwdata_rs1 (d_fwd_rfwdata_rs1),
        .d_fwd_rfwdata_rs2 (d_fwd_rfwdata_rs2)
    );

    a_stage
      a_stage (
        .clk               (clk),
        .rst               (rst),
        .stall             (hzd_stall_a),

        .d_rs1_data        (d_rs1_data),
        .d_rs2_data        (d_rs2_data),
        .d_aluin_b_is_imm  (d_aluin_b_is_imm),
        .d_imm             (d_imm),
        .d_opcode          (d_opcode),
        .d_funct3          (d_funct3),
        .d_funct7          (d_funct7),
        .d_is_store        (d_is_store),
        .d_is_load         (d_is_load),
        .d_is_jal          (d_is_jal),
        .d_writes_rd       (d_writes_rd),
        .d_rf_waddr_d      (d_rf_waddr_d),
        .d_fwd_aluout_rs1  (d_fwd_aluout_rs1),
        .d_fwd_aluout_rs2  (d_fwd_aluout_rs2),
        .d_fwd_rfwdata_rs1 (d_fwd_rfwdata_rs1),
        .d_fwd_rfwdata_rs2 (d_fwd_rfwdata_rs2),
        .rf_wdata          (rf_wdata),
        .d_pc              (d_pc),
        .d_pc_tgt          (d_pc_tgt),

        .a_aluout          (a_aluout),
        .a_rs2_data        (a_rs2_data),
        .a_is_store        (a_is_store),
        .a_is_load         (a_is_load),
        .a_writes_rd       (a_writes_rd),
        .a_rf_waddr_d      (a_rf_waddr_d),
        .a_pc              (a_pc),

        .a_btaken          (a_btaken),
        .a_pc_tgt          (a_pc_tgt),
        .a_is_jal          (a_is_jal)
    );

    m_stage
      m_stage (
        .clk           (clk),
        .rst           (rst),
        .run           (run),
        .stall         (hzd_stall_m),

        .a_is_store    (a_is_store),
        .a_aluout      (a_aluout),
        .a_rs2_data    (a_rs2_data),
        .a_is_load     (a_is_load),
        .a_writes_rd   (a_writes_rd),
        .a_rf_waddr_d  (a_rf_waddr_d),
        .a_pc          (a_pc),

        .l1d_req_rw    (l1d_req_rw),
        .l1d_req_valid (l1d_req_valid),
        .l1d_res_ready (l1d_res_ready),
        .l1d_req_addr  (l1d_req_addr),
        .l1d_req_data  (l1d_req_data),
        .l1d_res_data  (l1d_res_data),
        .m_wait        (m_wait),

        .m_dmem_rdata  (m_dmem_rdata),
        .m_is_load     (m_is_load),
        .m_writes_rd   (m_writes_rd),
        .m_aluout      (m_aluout),
        .m_rf_waddr_d  (m_rf_waddr_d),
        .m_pc          (m_pc)
    );

    wb_stage
      wb_stage (
        .clk          (clk),
        .rst          (rst),
        .run          (run),

        .m_is_load    (m_is_load),
        .m_writes_rd  (m_writes_rd),
        .m_rf_waddr_d (m_rf_waddr_d),
        .m_aluout     (m_aluout),
        .m_dmem_rdata (m_dmem_rdata),
        .m_pc         (m_pc),

        .rf_wen       (rf_wen),
        .rf_waddr     (rf_waddr),
        .rf_wdata     (rf_wdata),
        .wb_pc        (wb_pc)
    );

endmodule
