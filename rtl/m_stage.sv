`timescale 1ns / 1ps

`include "constants.sv"

module m_stage (
    input  logic                       clk,
    input  logic                       rst,
    input  logic                       run,
    input  logic                       stall,

    input  logic                       a_is_store,
    input  logic [`DATA_WORD_SIZE-1:0] a_aluout,
    input  logic [`DATA_WORD_SIZE-1:0] a_rs2_data,
    input  logic                       a_is_load,
    input  logic                       a_writes_rd,
    input  logic [4:0]                 a_rf_waddr_d,
    input  logic [`DATA_ADDR_SIZE-1:0] a_pc,

    // Data cache interface signals
    output logic                       l1d_req_rw,
    output logic                       l1d_req_valid,
    input  logic                       l1d_res_ready,
    output logic [`DATA_ADDR_SIZE-1:0] l1d_req_addr,
    output logic [`DATA_WORD_SIZE-1:0] l1d_req_data,
    input  logic [`DATA_WORD_SIZE-1:0] l1d_res_data,
    output logic                       m_wait,

    output reg [`DATA_WORD_SIZE-1:0]   m_aluout,
    output reg                         m_is_load,
    output reg                         m_writes_rd,
    output reg [`DATA_WORD_SIZE-1:0]   m_dmem_rdata,
    output reg [4:0]                   m_rf_waddr_d,
    output reg [`DATA_ADDR_SIZE-1:0]   m_pc
);

    assign l1d_req_rw = run & a_is_store;
    assign l1d_req_valid = run & (a_is_load | a_is_store);
    assign l1d_req_addr = a_aluout[`DATA_ADDR_SIZE-1:0];
    assign l1d_req_data = a_rs2_data;
    assign m_wait = l1d_req_valid & !l1d_res_ready;

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            m_is_load    <= 0;
            m_writes_rd  <= 0;
            m_dmem_rdata <= 0;
            m_rf_waddr_d <= 0;
            m_aluout     <= 0;
            m_pc         <= 0;
        end else if (stall) begin
            m_is_load    <= m_is_load;
            m_writes_rd  <= m_writes_rd;
            m_dmem_rdata <= m_dmem_rdata;
            m_rf_waddr_d <= m_rf_waddr_d;
            m_aluout     <= m_aluout;
            m_pc         <= m_pc;
        end else begin
            m_is_load    <= a_is_load;
            m_writes_rd  <= a_writes_rd;
            m_dmem_rdata <= l1d_res_data;
            m_rf_waddr_d <= a_rf_waddr_d;
            m_aluout     <= a_aluout;
            m_pc         <= a_pc;
        end
    end

endmodule
