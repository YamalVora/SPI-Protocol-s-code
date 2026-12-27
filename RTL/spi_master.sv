module spi_master_tx #(
    parameter int CLK_DIV = 4,
    parameter bit CPOL    = 1'b0,
    parameter bit CPHA    = 1'b0
)(
    input  logic       clk,
    input  logic       rst_n,
    input  logic [7:0] tx_data,
    input  logic       tx_valid,
    output logic       tx_ready,
    output logic       sclk,
    output logic       cs_n,
    output logic       mosi,
    output logic       busy
);

    typedef enum logic [1:0] {IDLE, SHIFT, DONE} state_t;
    state_t      state;
    logic [15:0] div_cnt;
    logic [3:0]  edge_cnt;
    logic [7:0]  shifter;

    wire tick = (div_cnt == CLK_DIV - 1);

    assign tx_ready = (state == IDLE);
    assign busy     = (state != IDLE);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= IDLE;
            div_cnt  <= '0;
            edge_cnt <= '0;
            shifter  <= '0;
            sclk     <= CPOL;
            cs_n     <= 1'b1;
            mosi     <= 1'b0;
        end else begin
            case (state)
                IDLE: begin
                    sclk <= CPOL;
                    cs_n <= 1'b1;
                    if (tx_valid) begin
                        shifter  <= tx_data;
                        edge_cnt <= '0;
                        div_cnt  <= '0;
                        cs_n     <= 1'b0;
                        if (!CPHA)
                            mosi <= tx_data[7];
                        state <= SHIFT;
                    end
                end

                SHIFT: begin
                    if (tick) begin
                        div_cnt <= '0;
                        sclk    <= ~sclk;

                        if (!CPHA) begin
                            if (edge_cnt[0] == 1'b1 && edge_cnt != 4'd15) begin
                                shifter <= {shifter[6:0], 1'b0};
                                mosi    <= shifter[6];
                            end
                        end else begin
                            if (edge_cnt[0] == 1'b0) begin
                                mosi    <= shifter[7];
                                shifter <= {shifter[6:0], 1'b0};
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
                        cs_n    <= 1'b1;
                        state   <= IDLE;
                    end else begin
                        div_cnt <= div_cnt + 1'b1;
                    end
                end
            endcase
        end
    end
endmodule