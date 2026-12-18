`timescale 1ns / 1ps

`include "constants.sv"

module pc_tgt_gen (
    input  logic [`DATA_ADDR_SIZE-1:0] pc,
    input  logic [`DATA_ADDR_SIZE-1:0] offset,

    output logic [`DATA_ADDR_SIZE-1:0] pc_tgt
);

    logic signed [`DATA_ADDR_SIZE-1:0] word_offset;
    assign word_offset = $signed(offset);

    assign pc_tgt = pc + word_offset;

endmodule
