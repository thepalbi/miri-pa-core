`timescale 1ns / 1ps

`include "constants.sv"

module f_stage (
    input  logic                       clk,
    input  logic                       rst,
    input  logic                       run,
    input  logic                       stall,
    input  logic                       nop,

    // PC write signals
    input  logic                       wen_pc,
    input  logic [`DATA_ADDR_SIZE-1:0] waddr_pc,

    // Instruction cache interface signals, read only
    output logic                       l1i_req_rw,
    output logic                       l1i_req_valid,
    input  logic                       l1i_res_ready,
    output logic [`DATA_ADDR_SIZE-1:0] l1i_req_addr,
    output logic [`DATA_WORD_SIZE-1:0] l1i_req_data,
    input  logic [`DATA_WORD_SIZE-1:0] l1i_res_data,
    output logic                       f_wait,

    // Stage interface
    output reg [`DATA_WORD_SIZE-1:0]   f_ir,
    output reg [`DATA_ADDR_SIZE-1:0]   f_ir_pc
);

    // If redirect comes while waiting l1i, save the redirect. When instruction is ready, drop it and go to the saved redirect.
    typedef enum {
        FETCH,
        DROP
    } state_t;
    state_t state, next;

    logic [`DATA_ADDR_SIZE-1:0] pc;
    reg   [`DATA_ADDR_SIZE-1:0] redirect_tgt;
    logic                       drop;
    logic                       pc_stall;
    logic                       pc_wen;
    logic [`DATA_ADDR_SIZE-1:0] pc_waddr;

    assign pc_stall = stall | f_wait;
    assign pc_wen = wen_pc | drop;
    assign pc_waddr = drop ? redirect_tgt : waddr_pc;

    assign l1i_req_rw = 0;
    assign l1i_req_valid = run;
    assign l1i_req_addr = pc;
    assign l1i_req_data = 0;
    assign f_wait = l1i_req_valid & !l1i_res_ready;

    pc
      pc_mod (
        .clk     (clk),
        .rst     (rst),
        .run     (run),
        .stall   (pc_stall),
        .w_en    (pc_wen),
        .addr_in (pc_waddr),
        .out     (pc)
    );

    // FSM
    always_comb begin : fsm_next_state_pick
        next = state;
        case (state)
            FETCH:   if (wen_pc & f_wait)
                next = DROP;
            DROP:    if (!f_wait)
                next = FETCH;
            default: next = FETCH;
        endcase
    end

    always_comb begin : fsm_state_ctrl
        drop = 0;

        case (state)
            FETCH: begin end
            DROP: drop = 1;
            default: begin end
        endcase
    end

    always_ff @(posedge clk or posedge rst) begin : fsm_next_state_write
        if (rst) begin
            state        <= FETCH;
            redirect_tgt <= 0;
        end else if (!run | stall) begin
            state        <= state;
            redirect_tgt <= redirect_tgt;
        end else begin
            state        <= next;
            redirect_tgt <= pc_waddr;
        end
    end

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            f_ir    <= 0;
            f_ir_pc <= 0;
        end else if (!run | stall) begin
            f_ir    <= f_ir;
            f_ir_pc <= f_ir_pc;
        end else if (nop | drop) begin
            f_ir    <= `INSTR_NOP;
            f_ir_pc <= 0;
        end else begin
            f_ir    <= l1i_res_data;
            f_ir_pc <= pc;
        end
    end

endmodule
