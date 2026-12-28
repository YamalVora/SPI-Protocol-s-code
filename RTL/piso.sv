`timescale 1ns/1ps
module piso #(
    parameter int WIDTH = 32
)(
    input  logic             clk,
    input  logic             rst_n,
    input  logic             load,
    input  logic [WIDTH-1:0] parallel_in,
    input  logic             shift_en,
    output logic             serial_out,
    output logic             busy,
    output logic             done
);

    logic [WIDTH-1:0]             shifter;
    logic [$clog2(WIDTH+1)-1:0] bits_left;

    assign busy       = (bits_left != 0);
    assign serial_out = shifter[WIDTH-1];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            shifter   <= '0;
            bits_left <= '0;
            done      <= 1'b0;
        end else begin
            done <= 1'b0;
            if (load) begin
                shifter   <= parallel_in;
                bits_left <= WIDTH[$clog2(WIDTH+1)-1:0];
            end else if (shift_en && (bits_left != 0)) begin
                shifter <= {shifter[WIDTH-2:0], 1'b0};
                if (bits_left == 1) begin
                    bits_left <= '0;
                    done      <= 1'b1;
                end else begin
                    bits_left <= bits_left - 1'b1;
                end
            end
        end
    end
endmodule