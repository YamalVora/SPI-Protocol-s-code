`timescale 1ns/1ps

module spi_top #(
    parameter int CLK_DIV = 4,
    parameter bit CPOL    = 1'b0,
    parameter bit CPHA    = 1'b0
)(
    input  logic        clk,
    input  logic        rst_n,

    input  logic        bidir_en, // 0 = unidirectional SPI -> PISO -> serial SRAM, 1 = bidirectional SPI

    // Host SPI master port (drives active master and receives readback in bidir mode)
    input  logic [7:0]  tx_data,
    input  logic        tx_valid,
    input  logic        keep_cs,
    output logic        tx_ready,
    output logic [7:0]  rx_data,
    output logic        rx_valid,
    output logic        busy,

    // 32-bit PISO parallel-to-serial block (manual overrides still supported if needed)
    input  logic        piso_load,
    input  logic [31:0] piso_in,
    input  logic        piso_shift,
    output logic        piso_out,
    output logic        piso_busy,
    output logic        piso_done,

    // Serial 32-bit PISO bank output to SRAM cell
    output logic        sram_serial_out,

    // External SRAM bus
    output logic        ce_n,
    output logic        we_n,
    output logic        oe_n,
    output logic [4:0]  addr,
    output logic [31:0] wdata,
    input  logic [31:0] rdata
);

    logic        uni_sclk, uni_cs_n, uni_mosi;
    logic        uni_tx_ready, uni_busy;
    logic [7:0]  uni_rx_data;
    logic        uni_rx_valid;

    logic        bi_sclk, bi_cs_n, bi_mosi, bi_miso;
    logic        bi_tx_ready, bi_busy;
    logic [7:0]  bi_rx_data;
    logic        bi_rx_valid;
    logic [7:0]  slv_rx_data;
    logic        slv_rx_valid;
    logic        slv_tx_ready;

    logic [7:0]  ctrl_rx_data;
    logic        ctrl_rx_valid;
    logic        ctrl_rx_ready;
    logic [7:0]  ctrl_tx_data;
    logic        ctrl_tx_valid;
    logic        ctrl_tx_ready;

    // Unidirectional 4-byte assembler -> PISO bank auto-sequencer
    typedef enum logic [1:0] {
        ASM_COLLECT,
        ASM_LOAD,
        ASM_SHIFT
    } asm_state_t;

    asm_state_t  asm_state;
    logic [31:0] asm_word;
    logic [1:0]  asm_byte_cnt;
    logic [31:0] piso_bank_in;
    logic        auto_piso_load;
    logic        auto_piso_shift;

    // Unidirectional SPI master (TX only)
    spi_master_tx #(
        .CLK_DIV (CLK_DIV),
        .CPOL    (CPOL),
        .CPHA    (CPHA)
    ) uni_master (
        .clk      (clk),
        .rst_n    (rst_n),
        .tx_data  (tx_data),
        .tx_valid (tx_valid && !bidir_en),
        .tx_ready (uni_tx_ready),
        .sclk     (uni_sclk),
        .cs_n     (uni_cs_n),
        .mosi     (uni_mosi),
        .busy     (uni_busy)
    );

    // Unidirectional SPI slave (RX only -> feeds 32-bit PISO assembler)
    spi_slave_rx #(
        .CPOL (CPOL),
        .CPHA (CPHA)
    ) uni_slave (
        .clk      (clk),
        .rst_n    (rst_n),
        .sclk     (uni_sclk),
        .cs_n     (uni_cs_n),
        .mosi     (uni_mosi),
        .rx_data  (uni_rx_data),
        .rx_valid (uni_rx_valid)
    );

    // Bidirectional SPI master (TX + RX)
    spi_master_trx #(
        .CLK_DIV (CLK_DIV),
        .CPOL    (CPOL),
        .CPHA    (CPHA)
    ) bi_master (
        .clk      (clk),
        .rst_n    (rst_n),
        .tx_data  (tx_data),
        .tx_valid (tx_valid && bidir_en),
        .keep_cs  (keep_cs),
        .tx_ready (bi_tx_ready),
        .sclk     (bi_sclk),
        .cs_n     (bi_cs_n),
        .mosi     (bi_mosi),
        .miso     (bi_miso),
        .rx_data  (bi_rx_data),
        .rx_valid (bi_rx_valid),
        .busy     (bi_busy)
    );

    // Bidirectional SPI slave (RX from master, TX readback from SRAM controller)
    spi_slave_trx #(
        .CPOL (CPOL),
        .CPHA (CPHA)
    ) bi_slave (
        .clk      (clk),
        .rst_n    (rst_n),
        .sclk     (bi_sclk),
        .cs_n     (bi_cs_n),
        .mosi     (bi_mosi),
        .miso     (bi_miso),
        .rx_data  (slv_rx_data),
        .rx_valid (slv_rx_valid),
        .tx_data  (ctrl_tx_data),
        .tx_valid (ctrl_tx_valid && bidir_en),
        .tx_ready (slv_tx_ready)
    );

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            asm_state      <= ASM_COLLECT;
            asm_word       <= 32'h0;
            asm_byte_cnt   <= 2'd0;
            piso_bank_in   <= 32'h0;
            auto_piso_load <= 1'b0;
            auto_piso_shift<= 1'b0;
        end else begin
            auto_piso_load  <= 1'b0;
            auto_piso_shift <= 1'b0;

            case (asm_state)
                ASM_COLLECT: begin
                    if (!bidir_en && uni_rx_valid) begin
                        logic [31:0] next_word;
                        next_word = {uni_rx_data, asm_word[31:8]};
                        asm_word  <= next_word;
                        if (asm_byte_cnt == 2'd3) begin
                            piso_bank_in   <= next_word;
                            asm_byte_cnt   <= 2'd0;
                            auto_piso_load <= 1'b1;
                            asm_state      <= ASM_SHIFT;
                        end else begin
                            asm_byte_cnt <= asm_byte_cnt + 2'd1;
                        end
                    end
                end

                ASM_LOAD: begin
                    auto_piso_load <= 1'b1;
                    asm_state      <= ASM_SHIFT;
                end

                ASM_SHIFT: begin
                    if (piso_done || (!piso_busy && !auto_piso_load)) begin
                        asm_state <= ASM_COLLECT;
                    end else begin
                        auto_piso_shift <= 1'b1;
                    end
                end

                default: asm_state <= ASM_COLLECT;
            endcase
        end
    end

    // 32-bit PISO bank (auto-driven in unidirectional mode, compatible with manual pins)
    piso #(.WIDTH(32)) piso_inst (
        .clk         (clk),
        .rst_n       (rst_n),
        .load        (piso_load  || auto_piso_load),
        .parallel_in (piso_load  ? piso_in : piso_bank_in),
        .shift_en    (piso_shift || auto_piso_shift),
        .serial_out  (piso_out),
        .busy        (piso_busy),
        .done        (piso_done)
    );

    assign sram_serial_out = rst_n ? piso_out : 1'b0;

    // Route host status/RX signals from the active SPI mode
    assign tx_ready = bidir_en ? bi_tx_ready : uni_tx_ready;
    assign rx_data  = bidir_en ? bi_rx_data  : 8'h00;
    assign rx_valid = bidir_en ? bi_rx_valid : 1'b0;
    assign busy     = bidir_en ? bi_busy     : uni_busy;

    // Route bidirectional SPI slave stream into SRAM controller
    assign ctrl_rx_data  = slv_rx_data;
    assign ctrl_rx_valid = bidir_en ? slv_rx_valid : 1'b0;
    assign ctrl_tx_ready = bidir_en ? slv_tx_ready : 1'b0;

    // Burst/word SRAM controller
    sram_controller sram_ctrl (
        .clk      (clk),
        .rst_n    (rst_n),
        .rx_data  (ctrl_rx_data),
        .rx_valid (ctrl_rx_valid),
        .rx_ready (ctrl_rx_ready),
        .tx_data  (ctrl_tx_data),
        .tx_valid (ctrl_tx_valid),
        .tx_ready (ctrl_tx_ready),
        .ce_n     (ce_n),
        .we_n     (we_n),
        .oe_n     (oe_n),
        .addr     (addr),
        .wdata    (wdata),
        .rdata    (rdata)
    );

endmodule