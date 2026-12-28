`timescale 1ns / 1ps

`include "constants.sv"

module a_stage (
    input  logic                       clk,
    input  logic                       rst,
    input  logic                       stall,

    input  logic [`DATA_WORD_SIZE-1:0] d_rs1_data,
    input  logic [`DATA_WORD_SIZE-1:0] d_rs2_data,
    input  logic                       d_aluin_b_is_imm,
    input  logic [`DATA_WORD_SIZE-1:0] d_imm,
    input  logic [6:0]                 d_opcode,
    input  logic [2:0]                 d_funct3,
    input  logic [6:0]                 d_funct7,
    input  logic                       d_is_store,
    input  logic                       d_is_load,
    input  logic                       d_is_jal,
    input  logic                       d_writes_rd,
    input  logic [4:0]                 d_rf_waddr_d,
    input  logic                       d_fwd_aluout_rs1,
    input  logic                       d_fwd_aluout_rs2,
    input  logic                       d_fwd_rfwdata_rs1,
    input  logic                       d_fwd_rfwdata_rs2,
    input  logic [`DATA_WORD_SIZE-1:0] rf_wdata,
    input  logic [`DATA_ADDR_SIZE-1:0] d_pc,
    input  logic [`DATA_ADDR_SIZE-1:0] d_pc_tgt,

    output reg [`DATA_WORD_SIZE-1:0]   a_aluout,
    output reg [`DATA_WORD_SIZE-1:0]   a_rs2_data,
    output reg                         a_is_store,
    output reg                         a_is_load,
    output reg                         a_writes_rd,
    output reg [4:0]                   a_rf_waddr_d,
    output reg [`DATA_ADDR_SIZE-1:0]   a_pc,

    // branch/jal result
    output logic                       a_btaken,
    output logic [`DATA_ADDR_SIZE-1:0] a_pc_tgt,
    output logic                       a_is_jal
);
    logic [`DATA_WORD_SIZE-1:0] aluout;
    logic [`DATA_WORD_SIZE-1:0] aluin_a;
    logic [`DATA_WORD_SIZE-1:0] aluin_b;
    logic [`DATA_WORD_SIZE-1:0] rs1_data;
    logic [`DATA_WORD_SIZE-1:0] rs2_data;
    logic                       btaken;
    logic                       is_store;
    logic                       is_load;
    logic                       writes_rd;
    logic [4:0]                 rf_waddr_d;

    assign is_store = d_is_store;

    //aluin MUX for forwarding BEFORE selecting reg or imm
    assign rs1_data = d_fwd_aluout_rs1 ? a_aluout : d_fwd_rfwdata_rs1 ? rf_wdata : d_rs1_data;
    assign rs2_data = d_fwd_aluout_rs2 ? a_aluout : d_fwd_rfwdata_rs2 ? rf_wdata : d_rs2_data;

    //aluin MUX for reg or imm
    assign aluin_a = rs1_data;
    assign aluin_b = d_aluin_b_is_imm ? d_imm : rs2_data;

    assign is_load = d_is_load;
    assign writes_rd = d_writes_rd;
    assign rf_waddr_d = d_rf_waddr_d;
    assign a_btaken = btaken;
    assign a_pc_tgt = d_pc_tgt;
    assign a_is_jal = d_is_jal;

    // TODO(jal link): jal sets writes_rd but currently rd gets 0.

    alu
      alu (
        .input1 (aluin_a),
        .input2 (aluin_b),
        .opcode (d_opcode),
        .funct3 (d_funct3),
        .funct7 (d_funct7),
        .result (aluout),
        .taken  (btaken)
    );

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            a_aluout     <= 0;
            a_rs2_data   <= 0;
            a_is_store   <= 0;
            a_is_load    <= 0;
            a_writes_rd  <= 0;
            a_rf_waddr_d <= 0;
            a_pc         <= 0;
        end else if (stall) begin
            a_aluout     <= a_aluout;
            a_rs2_data   <= a_rs2_data;
            a_is_store   <= a_is_store;
            a_is_load    <= a_is_load;
            a_writes_rd  <= a_writes_rd;
            a_rf_waddr_d <= a_rf_waddr_d;
            a_pc         <= a_pc;
        end else begin
            a_aluout     <= aluout;
            a_rs2_data   <= rs2_data;
            a_is_store   <= is_store;
            a_is_load    <= is_load;
            a_writes_rd  <= writes_rd;
            a_rf_waddr_d <= rf_waddr_d;
            a_pc         <= d_pc;
        end

    end


endmodule
