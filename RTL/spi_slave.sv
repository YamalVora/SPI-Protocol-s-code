module spi_slave_rx #(
    parameter bit CPOL = 1'b0,
    parameter bit CPHA = 1'b0
)(
    input  logic       clk,
    input  logic       rst_n,
    input  logic       sclk,
    input  logic       cs_n,
    input  logic       mosi,
    output logic [7:0] rx_data,
    output logic       rx_valid
);

    logic [2:0] sclk_q;
    logic [1:0] cs_q;
    logic [1:0] mosi_q;
    logic [2:0] bit_cnt;
    logic [7:0] shifter;

    wire rise        = (sclk_q[2:1] == 2'b01);
    wire fall        = (sclk_q[2:1] == 2'b10);
    wire sample_edge = CPOL ? (CPHA ? rise : fall) : (CPHA ? fall : rise);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sclk_q <= {3{CPOL}};
            cs_q   <= 2'b11;
            mosi_q <= 2'b00;
        end else begin
            sclk_q <= {sclk_q[1:0], sclk};
            cs_q   <= {cs_q[0], cs_n};
            mosi_q <= {mosi_q[0], mosi};
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bit_cnt  <= '0;
            shifter  <= '0;
            rx_data  <= '0;
            rx_valid <= 1'b0;
        end else begin
            rx_valid <= 1'b0;
            if (cs_q[1]) begin
                bit_cnt <= '0;
                shifter <= '0;
            end else if (sample_edge) begin
                logic [7:0] next_byte;
                next_byte = {shifter[6:0], mosi_q[1]};
                shifter   <= next_byte;
                if (bit_cnt == 3'd7) begin
                    rx_data  <= next_byte;
                    rx_valid <= 1'b1;
                    bit_cnt  <= '0;
                end else begin
                    bit_cnt <= bit_cnt + 1'b1;
                end
            end
        end
    end
endmodule