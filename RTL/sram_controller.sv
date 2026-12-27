
`timescale 1ns/1ps

module sram_controller (
    input logic clk,
    input logic rst_n,
    input logic [7:0] rx_data,
    input logic rx_valid,
    output logic rx_ready,
    output logic [7:0] tx_data,
    output logic tx_valid,
    input logic tx_ready,
    output logic ce_n,
    output logic we_n,
    output logic oe_n,
    output logic [4:0] addr,
    output logic [31:0] wdata,
    input logic [31:0] rdata
);

    typedef enum logic [3:0] {
        S_IDLE,
        S_GET_ADDR,
        S_RX_WORD,
        S_WR_STROBE,
        S_WR_NEXT,
        S_RD_REQ,
        S_RD_WAIT,
        S_TX_WORD,
        S_RD_DRAIN
    } state_t;

    state_t state;
    logic [1:0] byte_cnt;
    logic [5:0] burst_cnt;
    logic rw_mode;
    logic [31:0] word_buf;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= S_IDLE;
            byte_cnt <= '0;
            burst_cnt <= '0;
            rw_mode <= 1'b0;
            addr <= '0;
            wdata <= '0;
            word_buf <= '0;
            ce_n <= 1'b1;
            we_n <= 1'b1;
            oe_n <= 1'b1;
            tx_data <= '0;
            tx_valid <= 1'b0;
            rx_ready <= 1'b0;
        end else begin
            case (state)
                S_IDLE: begin
                    ce_n <= 1'b1;
                    we_n <= 1'b1;
                    oe_n <= 1'b1;
                    tx_valid <= 1'b0;
                    rx_ready <= 1'b1;
                    if (rx_valid && rx_ready) begin
                        burst_cnt <= {1'b0,rx_data[5:1]};
                        rw_mode <= rx_data[0];
                        rx_ready <= 1'b0;
                        state <= S_GET_ADDR;
                    end
                end

                S_GET_ADDR: begin
                    ce_n <= 1'b1;
                    we_n <= 1'b1;
                    oe_n <= 1'b1;
                    tx_valid <= 1'b0;
                    rx_ready <= 1'b1;
                    if (rx_valid && rx_ready) begin
                        addr <= rx_data[4:0];
                        rx_ready <= 1'b0;
                        byte_cnt <= 2'd0;
                        if (burst_cnt == 6'd0)
                            state <= S_IDLE;
                        else if (!rw_mode)
                            state <= S_RX_WORD;
                        else
                            state <= S_RD_REQ;
                    end
                end

                S_RX_WORD: begin
                    ce_n <= 1'b1;
                    we_n <= 1'b1;
                    oe_n <= 1'b1;
                    tx_valid <= 1'b0;
                    rx_ready <= 1'b1;
                    if (rx_valid && rx_ready) begin
                        word_buf[byte_cnt*8 +: 8] <= rx_data;
                        if (byte_cnt == 2'd3) begin
                            wdata <= {rx_data,word_buf[23:0]};
                            byte_cnt <= 2'd0;
                            rx_ready <= 1'b0;
                            state <= S_WR_STROBE;
                        end else begin
                            byte_cnt <= byte_cnt + 2'd1;
                        end
                    end
                end

                S_WR_STROBE: begin
                    ce_n <= 1'b0;
                    we_n <= 1'b0;
                    oe_n <= 1'b1;
                    tx_valid <= 1'b0;
                    rx_ready <= 1'b0;
                    state <= S_WR_NEXT;
                end

                S_WR_NEXT: begin
                    ce_n <= 1'b1;
                    we_n <= 1'b1;
                    oe_n <= 1'b1;
                    tx_valid <= 1'b0;
                    rx_ready <= 1'b0;
                    if (burst_cnt <= 6'd1) begin
                        burst_cnt <= 6'd0;
                        state <= S_IDLE;
                    end else begin
                        burst_cnt <= burst_cnt - 6'd1;
                        byte_cnt <= 2'd0;
                        addr <= addr + 5'd1;
                        state <= S_RX_WORD;
                    end
                end

                S_RD_REQ: begin
                    rx_ready <= 1'b0;
                    tx_valid <= 1'b0;
                    if (burst_cnt == 6'd0) begin
                        ce_n <= 1'b1;
                        we_n <= 1'b1;
                        oe_n <= 1'b1;
                        state <= S_IDLE;
                    end else begin
                        ce_n <= 1'b0;
                        we_n <= 1'b1;
                        oe_n <= 1'b0;
                        byte_cnt <= 2'd0;
                        state <= S_RD_WAIT;
                    end
                end

                S_RD_WAIT: begin
                    rx_ready <= 1'b0;
                    ce_n <= 1'b0;
                    we_n <= 1'b1;
                    oe_n <= 1'b0;
                    word_buf <= rdata;
                    byte_cnt <= 2'd0;
                    tx_data <= rdata[7:0];
                    tx_valid <= 1'b1;
                    state <= S_TX_WORD;
                end

                S_TX_WORD: begin
                    ce_n <= 1'b1;
                    we_n <= 1'b1;
                    oe_n <= 1'b1;
                    rx_ready <= 1'b0;
                    if (tx_valid && tx_ready) begin
                        if (byte_cnt == 2'd3) begin
                            tx_valid <= 1'b0;
                            byte_cnt <= 2'd0;
                            if (burst_cnt <= 6'd1) begin
                                burst_cnt <= 6'd0;
                                state <= S_RD_DRAIN;
                            end else begin
                                burst_cnt <= burst_cnt - 6'd1;
                                addr <= addr + 5'd1;
                                state <= S_RD_REQ;
                            end
                        end else begin
                            byte_cnt <= byte_cnt + 2'd1;
                            tx_data <= word_buf[(byte_cnt + 2'd1)*8 +: 8];
                            tx_valid <= 1'b1;
                        end
                    end
                end

                S_RD_DRAIN: begin
                    ce_n <= 1'b1;
                    we_n <= 1'b1;
                    oe_n <= 1'b1;
                    tx_valid <= 1'b0;
                    rx_ready <= 1'b0;
                    if (rx_valid)
                        state <= S_IDLE;
                end

                default: begin
                    state <= S_IDLE;
                    ce_n <= 1'b1;
                    we_n <= 1'b1;
                    oe_n <= 1'b1;
                    tx_valid <= 1'b0;
                    rx_ready <= 1'b0;
                end
            endcase
        end
    end
endmodule
