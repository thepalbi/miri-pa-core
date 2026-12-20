`timescale 1ns / 1ps

`include "constants.sv"
`include "interfaces.sv"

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
        REQ_READY,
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
    localparam ways       = 2;

    typedef struct packed {
        logic                valid;
        logic                dirty;
        logic [tag_size-1:0] tag;
    } meta_t;

    initial begin : debug_req_addr_format
        $display("req_addr format: [   tag   |   idx   |   wrd   |   byt   |wib]");
        $display(
            "req_addr format: [31 %d|%d %d|%d %d|1 0]",
            index_bits,
            index_bits - 1,
            wbp_bits,
            wbp_bits - 1,
            2
        );
    end

    // State

    // The cache's data is expressed as a 2d data array. Rows are the sets, and cols are the ways.
    reg [words_per_block-1:0][`DATA_WORD_SIZE-1:0] data[num_sets-1:0][ways-1:0];

    meta_t meta[num_sets-1:0][ways-1:0];

    reg lru[num_sets-1:0];

    `ifdef DEBUG_CACHE
        integer clk_ctr;
    `endif

    // Control signals declaration

    logic [tag_size-1:0]                             req_tag;
    logic [$clog2(num_sets)-1:0]                     req_index;
    logic [$clog2(words_per_block)-1:0]              req_word;
    meta_t                                           block_meta_way1;
    meta_t                                           block_meta_way2;
    meta_t                                           block_meta_lru;
    logic                                            tag_compare_way1;
    logic                                            tag_compare_way2;
    logic                                            hit_way1;
    logic                                            hit_way2;
    logic                                            hit;
    logic                                            lru_after_hit;
    logic [words_per_block-1:0][`DATA_WORD_SIZE-1:0] picked_block;
    logic [`DATA_WORD_SIZE-1:0]                      picked_word;
    logic                                            alloc_wen;
    logic                                            mem_req_addr_writeback;
    ready_valid #(
        .data_size(`DATA_WORD_SIZE * words_per_block)
    )::rv_req_iface                               mem_req;
    ready_valid #()::rv_res_iface                 cpu_res;
    logic                                         curr_lru;
    logic [(`DATA_WORD_SIZE*words_per_block)-1:0] curr_lru_data;
    logic [`DATA_ADDR_SIZE-1:0]                   curr_lru_block_addr; // Mem addr of the LRU block
    logic [`DATA_ADDR_SIZE-1:0]                   cpu_req_block_addr;

    // Datapath

    assign req_word = req_addr[wbp_bits-1:2];
    assign req_index = req_addr[index_bits-1:wbp_bits];
    assign req_tag = req_addr[`DATA_ADDR_SIZE-1:index_bits];

    assign block_meta_way1 = meta[req_index][0];
    assign block_meta_way2 = meta[req_index][1];
    assign block_meta_lru = meta[req_index][curr_lru];

    assign res_ready = cpu_res.ready;
    assign res_data = cpu_res.data;

    assign mem_req_rw = mem_req.rw;
    assign mem_req_valid = mem_req.valid;
    assign mem_req_addr = mem_req.addr;
    assign mem_req_data = mem_req.data;

    // curr_lru will pick the "least recently used block"
    assign curr_lru = lru[req_index];
    assign curr_lru_data = data[req_index][curr_lru];

    assign curr_lru_block_addr = {block_meta_lru.tag, req_index, {wbp_bits {1'b0}}};
    assign cpu_req_block_addr = {req_tag, req_index, {wbp_bits {1'b0}}};

    always_comb begin : read_path_ctrl
        tag_compare_way1 = block_meta_way1.tag == req_tag;
        tag_compare_way2 = block_meta_way2.tag == req_tag;

        hit_way1 = tag_compare_way1 && block_meta_way1.valid;
        hit_way2 = tag_compare_way2 && block_meta_way2.valid;

        hit           = hit_way1 || hit_way2;
        picked_block  = hit_way1 ? data[req_index][0] : data[req_index][1];
        picked_word   = picked_block[req_word];
        lru_after_hit = hit_way1 ? 1 : 0;
    end

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            `ifdef DEBUG_CACHE
                clk_ctr <= 0;
            `endif
            for (int i = 0; i < num_sets; i++) begin
                lru[i]     <= 0;
                meta[i][0] <= 0;
            end
        end else begin
            `ifdef DEBUG_CACHE
                clk_ctr <= clk_ctr + 1;
            `endif
            // To pick the "hitted" way, if !hit_way1, 0 will be written which means way 1. If not, way 2.
            if (hit) begin
                lru[req_index] <= lru_after_hit;
                if (req_rw) begin
                    data[req_index][hit_way2][req_word] <= req_data;
                    meta[req_index][hit_way2] <= '{
                        valid: 1,
                        dirty: 1,
                        tag:   req_tag
                    };
                end
            end else if (alloc_wen && mem_res_ready) begin
                data[req_index][curr_lru] <= mem_res_data;
            end
        end
    end

    // FSM
    always_comb begin : fsm_next_state_pick
        next = state;
        case (state)
            IDLE:         if (req_valid)
                next = COMPARE_TAG;
            COMPARE_TAG: begin
                if (hit)
                    next = REQ_READY;
                else if (!hit && block_meta_lru.valid && block_meta_lru.dirty)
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
            REQ_READY: begin
                next = IDLE;
            end
            default:      next = IDLE;  // TODO: What's the correct way to handle defaults
        endcase
    end

    always_comb begin : fsm_state_ctrl
        alloc_wen = 0;

        mem_req.rw             = 0;
        mem_req.valid          = 0;
        mem_req_addr_writeback = 0;
        mem_req.addr           = mem_req_addr_writeback ? curr_lru_block_addr : cpu_req_block_addr;
        mem_req.data           = curr_lru_data;

        cpu_res.ready = 0;
        cpu_res.data  = picked_word;

        case (state)
            IDLE: begin end
            COMPARE_TAG: begin end
            REQ_READY: begin
                cpu_res.ready = 1;
            end
            default: begin end
            WRITE_BACK: begin
                mem_req.rw             = 1;
                mem_req.valid          = 1;
                mem_req_addr_writeback = 1;
            end
            MEM_READ_REQ: begin
                mem_req.valid = 1;
            end
            ALLOCATE: begin
                alloc_wen = 1;
            end
        endcase
    end

    always_ff @(posedge clk or posedge rst) begin : fsm_next_state_write
        if (rst) begin
            $display("[fsm_next_state_write] [clk %d] rst, next_state = IDLE", clk_ctr);
            state <= IDLE;
        end else begin
            `ifdef DEBUG_CACHE
                if (state != next)
                $display("[fsm_next_state_write] [clk %d] clk, next_state = %s", clk_ctr, next.name);
            `endif
            state <= next;
        end
    end
endmodule
