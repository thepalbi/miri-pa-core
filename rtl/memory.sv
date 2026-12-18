`timescale 1ns / 1ps

`include "constants.sv"

module memory_bank #(
    parameter word_size = `DATA_WORD_SIZE,
    parameter addr_size = `DATA_ADDR_SIZE
) (
    input                        clk,
    input                        rst,

    // Write interface
    input                        wen,
    input  [addr_size-1:0]       waddr,
    input  [word_size-1:0]       wdata,

    // Read interface
    input  [addr_size-1:0]       raddr,
    output logic [word_size-1:0] rdata
);
    reg [7:0] bank[0:(2**addr_size)-1];

    integer i;
    always_ff @(posedge clk or posedge rst) begin : write_path
        if (rst) begin
            for (i = 0; i < (2**addr_size); i = i + 1)
                bank[i] <= 0;
        end else if (wen) begin
            bank[waddr]     <= wdata[7:0];
            bank[waddr + 1] <= wdata[15:8];
            bank[waddr + 2] <= wdata[23:16];
            bank[waddr + 3] <= wdata[31:24];
        end
    end

    always_comb
        rdata = {bank[raddr + 3], bank[raddr + 2], bank[raddr + 1], bank[raddr]};
endmodule
