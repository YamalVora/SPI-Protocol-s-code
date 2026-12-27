`timescale 1ns/1ps

module spi_master_trx #(
    parameter int CLK_DIV = 4,
    parameter bit CPOL    = 1'b0,
    parameter bit CPHA    = 1'b0
)(
    input  logic       clk,
    input  logic       rst_n,
    input  logic [7:0] tx_data,
    input  logic       tx_valid,
    input  logic       keep_cs,
    output logic       tx_ready,
    output logic       sclk,
    output logic       cs_n,
    output logic       mosi,
    input  logic       miso,
    output logic [7:0] rx_data,
    output logic       rx_valid,
    output logic       busy
);

    typedef enum logic [1:0] {IDLE, SHIFT, DONE} state_t;
    state_t      state;
    logic [15:0] div_cnt;
    logic [3:0]  edge_cnt;
    logic [7:0]  tx_shifter;
    logic [7:0]  rx_shifter;
    logic [2:0]  rx_cnt;

    wire tick       = (div_cnt == CLK_DIV - 1);
    wire next_sclk  = ~sclk;
    wire is_rising  = (!sclk && next_sclk);
    wire is_falling = (sclk && !next_sclk);
    wire sample_edge = CPOL ? (CPHA ? is_rising : is_falling)
                            : (CPHA ? is_falling : is_rising);

    assign tx_ready = (state == IDLE);
    assign busy     = (state != IDLE);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state      <= IDLE;
            div_cnt    <= '0;
            edge_cnt   <= '0;
            rx_cnt     <= '0;
            tx_shifter <= '0;
            rx_shifter <= '0;
            sclk       <= CPOL;
            cs_n       <= 1'b1;
            mosi       <= 1'b0;
            rx_data    <= '0;
            rx_valid   <= 1'b0;
        end else begin
            rx_valid <= 1'b0;

            case (state)
                IDLE: begin
                    sclk   <= CPOL;
                    rx_cnt <= '0;
                    if (!keep_cs)
                        cs_n <= 1'b1;

                    if (tx_valid) begin
                        tx_shifter <= tx_data;
                        rx_shifter <= '0;
                        edge_cnt   <= '0;
                        div_cnt    <= '0;
                        cs_n       <= 1'b0;
                        if (!CPHA)
                            mosi <= tx_data[7];
                        state <= SHIFT;
                    end
                end

                SHIFT: begin
                    if (tick) begin
                        div_cnt <= '0;
                        sclk    <= next_sclk;

                        if (sample_edge) begin
                            rx_shifter <= {rx_shifter[6:0], miso};
                            if (rx_cnt == 3'd7) begin
                                rx_data  <= {rx_shifter[6:0], miso};
                                rx_valid <= 1'b1;
                                rx_cnt   <= '0;
                            end else begin
                                rx_cnt <= rx_cnt + 1'b1;
                            end
                        end

                        if (!CPHA) begin
                            if (edge_cnt[0] == 1'b1 && edge_cnt != 4'd15) begin
                                mosi       <= tx_shifter[6];
                                tx_shifter <= {tx_shifter[6:0], 1'b0};
                            end
                        end else begin
                            if (edge_cnt == 4'd0 || (edge_cnt[0] == 1'b0 && edge_cnt != 4'd14)) begin
                                mosi       <= tx_shifter[7];
                                tx_shifter <= {tx_shifter[6:0], 1'b0};
                            end
                        end

                        if (edge_cnt == 4'd15)
                            state <= DONE;
                        else
                            edge_cnt <= edge_cnt + 1'b1;
                    end else begin
                        div_cnt <= div_cnt + 1'b1;
                    end
                end

                DONE: begin
                    if (tick) begin
                        div_cnt <= '0;
                        sclk    <= CPOL;
                        if (!keep_cs)
                            cs_n <= 1'b1;
                        state <= IDLE;
                    end else begin
                        div_cnt <= div_cnt + 1'b1;
                    end
                end

                default: begin
                    state <= IDLE;
                    cs_n  <= 1'b1;
                    sclk  <= CPOL;
                end
            endcase
        end
    end
endmodule