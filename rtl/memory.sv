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

    input                  mem_req_rw,
    input                  mem_req_valid,
    input  [addr_size-1:0] mem_req_addr,
    input  [data_size-1:0] mem_req_data,
    output                 mem_res_ready,
    output [data_size-1:0] mem_res_data
);
    typedef enum {
        IDLE,
        WAIT,
        RESPONSE
    } state_t;

    logic                 res_ready;
    logic [data_size-1:0] res_data;
    logic                 wait_finished;

    integer   wait_cnt;
    integer   wait_cnt_next;
    state_t   state, next;
    reg [7:0] bank[0:(2**addr_size)-1];

    assign mem_res_ready = res_ready;
    assign mem_res_data = res_data;
    assign wait_finished =
        wait_cnt == ((mem_req_rw ? wlat : rlat) - 1);  // -1 to account for 1 cycle delay

    always_comb begin : read_path
        for (int b = 0; b < data_size; b += 8)
            res_data[b+:8] = bank[mem_req_addr+addr_size'(b/8)];
    end

    always_ff @(posedge clk or posedge rst) begin : write_path
        if (rst) begin
            wait_cnt <= 0;
            for (int i = 0; i < (1 << addr_size); i++)
                bank[i] <= '0;
        end else begin
            wait_cnt <= wait_cnt_next;

            if (res_ready && mem_req_rw) begin
                for (int b = 0; b < data_size; b += 8)
                    bank[mem_req_addr+addr_size'(b/8)] <= mem_req_data[b+:8];
            end
        end
    end


    // always_comb rdata = {bank[raddr+3], bank[raddr+2], bank[raddr+1], bank[raddr]};

    // FSM

    always_comb begin : fsm_control
        res_ready     = 0;
        wait_cnt_next = wait_cnt;
        case (state)
            IDLE: begin
                wait_cnt_next = 1;
            end
            WAIT: begin
                wait_cnt_next = wait_cnt + 1;
            end
            RESPONSE: begin
                res_ready = 1;
            end
            default: begin end
        endcase
    end

    always_comb begin : fsm_pick_next_state
        next = state;
        case (state)
            IDLE:
                if (mem_req_valid) begin
                    if ((rlat == 1 && !mem_req_rw) || (wlat == 1 && mem_req_rw))
                        next = RESPONSE;
                    else
                        next = WAIT;
                end
            WAIT:
                if (wait_finished)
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
