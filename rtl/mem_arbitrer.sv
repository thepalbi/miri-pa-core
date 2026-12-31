`include "constants.sv"

module mem_arbitrer #(
    mem_data_bus_size = 128
) (
    input                          l1d_mem_req_rw,
    input                          l1d_mem_req_valid,
    input  [`DATA_ADDR_SIZE-1:0]   l1d_mem_req_addr,
    input  [mem_data_bus_size-1:0] l1d_mem_req_data,
    output                         l1d_mem_res_ready,
    output [mem_data_bus_size-1:0] l1d_mem_res_data,

    input                          l1i_mem_req_rw,
    input                          l1i_mem_req_valid,
    input  [`DATA_ADDR_SIZE-1:0]   l1i_mem_req_addr,
    input  [mem_data_bus_size-1:0] l1i_mem_req_data,
    output                         l1i_mem_res_ready,
    output [mem_data_bus_size-1:0] l1i_mem_res_data,

    // Interface to memory
    output                         mem_req_rw,
    output                         mem_req_valid,
    output [`DATA_ADDR_SIZE-1:0]   mem_req_addr,
    output [mem_data_bus_size-1:0] mem_req_data,
    input                          mem_res_ready,
    input  [mem_data_bus_size-1:0] mem_res_data
);

    typedef enum {
        ICACHE,
        DCACHE
    } priority_t;

    priority_t prior;

    logic                         req_rw;
    logic                         req_valid;
    logic [`DATA_ADDR_SIZE-1:0]   req_addr;
    logic [mem_data_bus_size-1:0] req_data;

    // ALWAYS SERVE DCACHE FIRST
    assign prior = l1d_mem_req_valid ? DCACHE : ICACHE;

    assign mem_req_rw = req_rw;
    assign mem_req_addr = req_addr;
    assign mem_req_data = req_data;
    assign mem_req_valid = req_valid;

    assign l1d_mem_res_ready = prior == DCACHE ? mem_res_ready : 0;
    assign l1d_mem_res_data = prior == DCACHE ? mem_res_data : '0;
    assign l1i_mem_res_ready = prior == ICACHE ? mem_res_ready : 0;
    assign l1i_mem_res_data = prior == ICACHE ? mem_res_data : '0;

    assign req_valid = l1d_mem_req_valid || l1i_mem_req_valid;

    always_comb begin
        if (prior == DCACHE) begin
            req_rw   = l1d_mem_req_rw;
            req_addr = l1d_mem_req_addr;
            req_data = l1d_mem_req_data;
        end else begin
            req_rw   = l1i_mem_req_rw;
            req_addr = l1i_mem_req_addr;
            req_data = l1i_mem_req_data;
        end
    end

endmodule
