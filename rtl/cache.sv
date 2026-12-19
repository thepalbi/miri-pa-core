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
    localparam meta_size  = tag_size + 2;  // valid, dirty
    localparam ways       = 2;
    localparam block_size = `DATA_WORD_SIZE * words_per_block;

    typedef struct packed {
        logic                valid;
        logic                dirty;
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
    reg [`DATA_WORD_SIZE-1:0] data[num_sets-1:0][ways-1:0][words_per_block-1:0];

    meta_t meta[num_sets-1:0][ways-1:0];

    reg lru[num_sets-1:0];

    // Control signals declaration

    logic [tag_size-1:0]                req_tag;
    logic [$clog2(num_sets)-1:0]        req_index;
    logic [$clog2(words_per_block)-1:0] req_word;
    meta_t                              block_meta_way1;
    meta_t                              block_meta_way2;
    meta_t                              block_meta_lru;
    logic                               tag_compare_way1;
    logic                               tag_compare_way2;
    logic                               hit_way1;
    logic                               hit_way2;
    logic                               hit;
    logic                               curr_lru;
    logic [`DATA_WORD_SIZE-1:0]         picked_block[words_per_block-1:0];
    logic [`DATA_WORD_SIZE-1:0]         picked_word;

    // Datapath

    assign req_word = req_addr[wbp_bits-1:2];
    assign req_index = req_addr[index_bits-1:wbp_bits];
    assign req_tag = req_addr[`DATA_ADDR_SIZE-1:index_bits];

    assign curr_lru = lru[req_index];
    assign block_meta_way1 = meta[req_index][0];
    assign block_meta_way2 = meta[req_index][1];
    assign block_meta_lru = meta[req_index][curr_lru];
    assign res_data = picked_word;

    always_comb begin : read_path
        tag_compare_way1 = block_meta_way1.tag == req_tag;
        tag_compare_way2 = block_meta_way2.tag == req_tag;

        hit_way1 = tag_compare_way1 && block_meta_way1.valid;
        hit_way2 = tag_compare_way2 && block_meta_way2.valid;

        hit          = hit_way1 || hit_way2;
        picked_block = hit_way1 ? data[req_index][0] : data[req_index][1];
        picked_word  = picked_block[req_word];
    end

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            for (int i = 0; i < num_sets; i++) begin
                lru[i]     <= 0;
                meta[i][0] <= 0;
            end
        end else begin
            if (hit) begin
                lru[req_index] <= hit_way2;  // If !hit_way1, 0 will be written which means way 1
            end else begin

            end
        end
    end

    always_ff @(pos) begin

    end

    // FSM
    always_comb begin : next_state_pick
        next = state;
        case (state)
            IDLE:         if (req_valid)
                next = COMPARE_TAG;
            COMPARE_TAG: begin
                if (hit)
                    next = IDLE;
                else if (!hit && block_valid
                             && block_dirty)  // TODO: In here I need to pick which block to write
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

    always_ff @(posedge clk or posedge rst) begin : next_state_write
        if (rst)
            state <= IDLE;
        else
            state <= next;
    end
endmodule
