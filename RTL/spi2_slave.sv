
`timescale 1ns/1ps
module spi_slave_trx #(
    parameter bit CPOL = 1'b0,
    parameter bit CPHA = 1'b0
)(
    input logic clk,
    input logic rst_n,
    input logic sclk,
    input logic cs_n,
    input logic mosi,
    output logic miso,
    output logic [7:0] rx_data,
    output logic rx_valid,
    input logic [7:0] tx_data,
    input logic tx_valid,
    output logic tx_ready
);
    logic [2:0] sclk_q;
    logic [1:0] cs_q;
    logic [1:0] mosi_q;
    logic [2:0] bit_cnt;
    logic [3:0] tx_bit_cnt;
    logic [7:0] rx_shifter;
    logic [7:0] tx_shifter;
    logic tx_loaded;

    wire rise = (sclk_q[2:1] == 2'b01);
    wire fall = (sclk_q[2:1] == 2'b10);
    wire sample_edge = CPOL ? (CPHA ? rise : fall) : (CPHA ? fall : rise);
    wire shift_edge = CPOL ? (CPHA ? fall : rise) : (CPHA ? rise : fall);

    assign tx_ready = !tx_loaded;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sclk_q <= {3{CPOL}};
            cs_q <= 2'b11;
            mosi_q <= 2'b00;
        end else begin
            sclk_q <= {sclk_q[1:0],sclk};
            cs_q <= {cs_q[0],cs_n};
            mosi_q <= {mosi_q[0],mosi};
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bit_cnt <= '0;
            tx_bit_cnt <= '0;
            rx_shifter <= '0;
            tx_shifter <= '0;
            tx_loaded <= 1'b0;
            rx_data <= '0;
            rx_valid <= 1'b0;
            miso <= 1'b0;
        end else begin
            rx_valid <= 1'b0;

            if (tx_valid && tx_ready) begin
                tx_shifter <= tx_data;
                tx_loaded <= 1'b1;
                if (!CPHA) begin
                    miso <= tx_data[7];
                    tx_bit_cnt <= 4'd1;
                end else begin
                    tx_bit_cnt <= 4'd0;
                end
            end

            if (cs_q[1]) begin
                bit_cnt <= '0;
                rx_shifter <= '0;
                if (!tx_loaded) begin
                    tx_bit_cnt <= '0;
                    miso <= 1'b0;
                end
            end else begin
                if (sample_edge) begin
                    logic [7:0] next_rx;
                    next_rx = {rx_shifter[6:0],mosi_q[1]};
                    rx_shifter <= next_rx;
                    if (bit_cnt == 3'd7) begin
                        rx_data <= next_rx;
                        rx_valid <= 1'b1;
                        bit_cnt <= '0;
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end

                if (shift_edge && tx_loaded) begin
                    if (CPHA) begin
                        miso <= tx_shifter[7-tx_bit_cnt];
                        if (tx_bit_cnt == 4'd7) begin
                            tx_bit_cnt <= '0;
                            tx_loaded <= 1'b0;
                        end else begin
                            tx_bit_cnt <= tx_bit_cnt + 1'b1;
                        end
                    end else begin
                        if (tx_bit_cnt == 4'd8) begin
                            tx_bit_cnt <= '0;
                            tx_loaded <= 1'b0;
                        end else begin
                            miso <= tx_shifter[7-tx_bit_cnt];
                            tx_bit_cnt <= tx_bit_cnt + 1'b1;
                        end
                    end
                end
            end
        end
    end
endmodule
