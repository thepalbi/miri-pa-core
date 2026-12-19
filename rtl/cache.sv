`timescale 1ns / 1ps

`include "constants.sv"

module cache #(
    parameter num_sets        = 2,
    parameter words_per_block = 4
) (
    input                                          clk,
    input                                          rst,

    // Cache to core interface
    input                                          req_rw,
    input                                          req_valid,
    output                                         res_ready,
    input  [`DATA_ADDR_SIZE-1:0]                   req_addr,
    input  [`DATA_WORD_SIZE-1:0]                   req_data,
    output [`DATA_WORD_SIZE-1:0]                   res_data,

    // Cache to downstream interface
    output                                         mem_req_rw,
    output                                         mem_req_valid,
    input                                          mem_res_ready,
    output [`DATA_ADDR_SIZE-1:0]                   mem_req_addr,
    output [(`DATA_WORD_SIZE*words_per_block)-1:0] mem_req_data,
    input  [(`DATA_WORD_SIZE*words_per_block)-1:0] mem_res_data
);

    typedef enum {
        IDLE,
        COMPARE_TAG,
        WRITE_BACK,
        MEM_READ_REQ,
        ALLOCATE
    } state_t;
    state_t state, next;

    // The following are the most-significant bit index in the indicated bit-range. For example
    // index bits are located in [index_bits - 1: wpb_bits].
    localparam wbp_bits   = $clog2(words_per_block) + 2;
    localparam index_bits = $clog2(num_sets) + wbp_bits;

    localparam tag_size   = `DATA_ADDR_SIZE - index_bits;
    localparam meta_size  = tag_size + 3;  // valid, dirty, lru
    localparam ways       = 2;
    localparam block_size = `DATA_WORD_SIZE * words_per_block;

    struct {
        logic                valid;
        logic                dirty;
        logic                lru;
        logic [tag_size-1:0] tag;
    } meta_t;

    initial begin : debug_req_addr_format
        $display("req_addr format: [   tag   |   idx   |   wrd   |   byt   |wib]");
        $display(
            "req_addr format: [31      %d|%d      %d|%d %d|1 0]",
            index_bits,
            index_bits - 1,
            wbp_bits,
            wbp_bits - 1,
            2
        );
    end

    // State

    // The cache's data is expressed as a 2d data array. Rows are the sets, and cols are the ways.
    reg [block_size-1:0] data[num_sets-1:0][ways-1:0];

    // {VALID, DIRTY, LRU, TAG[`tag_size-1:0]}
    reg [meta_size-1:0] meta[num_sets-1:0][ways-1:0];

    // Control signals declaration

    logic [tag_size-1:0]                req_tag;
    logic [$clog2(num_sets)-1:0]        req_index;
    logic [$clog2(words_per_block)-1:0] req_block;
    logic [meta_size-1:0]               block_meta_way1;
    logic [meta_size-1:0]               block_meta_way2;
    logic [tag_size-1:0]                block_tag_way1;
    logic [tag_size-1:0]                block_tag_way2;
    logic                               tag_compare_way1;
    logic                               tag_compare_way2;
    logic                               hit_way1;
    logic                               hit_way2;
    logic                               hit;

    // Helper functions



    // Datapath
    assign req_block = req_addr[wbp_bits-1:2];
    assign req_index = req_addr[index_bits-1:wbp_bits];
    assign req_tag = req_addr[`DATA_ADDR_SIZE-1:index_bits];

    assign block_meta_way1 = meta[req_index][0];
    assign block_meta_way2 = meta[req_index][1];
    assign block_tag_way1 = tag




    // Read-path control
    always_comb begin
        if (state == COMPARE_TAG) begin
            if (!req_rw) begin : compare_tag_read

            end
        end
    end

    // FSM
    always_comb begin : pick_next_state
        next = state;
        case (state)
            IDLE:         if (req_valid)
                next = COMPARE_TAG;
            COMPARE_TAG: begin
                if (hit)
                    next = IDLE;
                else if (!hit && block_valid && block_dirty)
                    next = WRITE_BACK;
                else  // miss and either not valid block or clean
                    next = MEM_READ_REQ;
            end
            WRITE_BACK:   if (mem_res_ready)
                next = MEM_READ_REQ;
            MEM_READ_REQ: if (mem_res_ready)
                next = ALLOCATE;
            ALLOCATE: begin  // Unconditional, state present to drive the write of read block
                next = COMPARE_TAG;
            end
            default:      next = IDLE;  // TODO: What's the correct way to handle defaults
        endcase
    end

    always_ff @(posedge clk or posedge rst) begin
        if (rst)
            state <= IDLE;
        else
            state <= next;
    end
endmodule
