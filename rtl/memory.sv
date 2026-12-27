`timescale 1ns / 1ps

`include "constants.sv"

module memory_bank #(
    parameter addr_size = `DATA_ADDR_SIZE,
    parameter data_size = `DATA_WORD_SIZE,
    parameter rlat      = 5,
    parameter wlat      = 5
) (
    input                  clk,
    input                  rst,

    input                  mem_req_rw_i,
    input                  mem_req_valid_i,
    input  [addr_size-1:0] mem_req_addr_i,
    input  [data_size-1:0] mem_req_data_i,
    output                 mem_res_ready_o,
    output [data_size-1:0] mem_res_data_o
);
    typedef enum {
        IDLE,
        WAIT,
        RESPONSE
    } state_t;

    logic                 en_wait_cnt;
    logic                 mem_res_ready;
    logic [data_size-1:0] mem_res_data;

    integer   wait_cnt;
    state_t   state, next;
    reg [7:0] bank[0:(2**addr_size)-1];

    assign mem_res_ready_o = mem_res_ready;
    assign mem_res_data_o = mem_res_data;

    always_comb begin : read_path
        for (int b = 0; b < data_size; b += 8)
            mem_res_data[b+:8] = bank[mem_req_addr_i+addr_size'(b/8)];
    end

    always_ff @(posedge clk or posedge rst) begin : write_path
        if (rst) begin
            wait_cnt <= 0;
            for (int i = 0; i < (1 << addr_size); i++)
                bank[i] <= '0;
        end else begin
            if (en_wait_cnt && wait_cnt == 0) begin
                wait_cnt <= mem_req_rw_i ? wlat - 1 : rlat - 1;
            end else if (en_wait_cnt)
                wait_cnt <= wait_cnt - 1;

            if (mem_res_ready && mem_req_rw_i) begin
                for (int b = 0; b < data_size; b += 8)
                    bank[mem_req_addr_i+addr_size'(b/8)] <= mem_req_data_i[b+:8];
            end
        end
    end


    // always_comb rdata = {bank[raddr+3], bank[raddr+2], bank[raddr+1], bank[raddr]};

    // FSM

    always_comb begin : fsm_control
        en_wait_cnt   = 0;
        mem_res_ready = 0;
        case (state)
            IDLE: begin end
            WAIT: begin
                if (wait_cnt > 0)
                    en_wait_cnt = 1;
            end
            RESPONSE: begin
                mem_res_ready = 1;
            end
            default: begin end
        endcase
    end

    always_comb begin : fsm_pick_next_state
        next = state;
        case (state)
            IDLE:
                if (mem_req_valid_i) begin
                    if ((rlat == 1 && !mem_req_rw_i) || (wlat == 1 && mem_req_rw_i))
                        next = RESPONSE;
                    else
                        next = WAIT;
                end
            WAIT:
                if (wait_cnt == 0)
                    next = RESPONSE;
            RESPONSE:
                next = IDLE;
            default: begin end
        endcase
    end

    always_ff @(posedge clk or posedge rst) begin : fsm_update_state
        if (rst)
            state <= IDLE;
        else
            state <= next;
    end
endmodule
