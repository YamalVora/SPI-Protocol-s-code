
`timescale 1ns/1ps
module spi_top_tb;
    logic clk = 0;
    logic rst_n, bidir_en;
    logic [7:0] tx_data;
    logic tx_valid, keep_cs, tx_ready;
    logic [7:0] rx_data;
    logic rx_valid, busy;
    logic piso_load;
    logic [31:0] piso_in;
    logic piso_shift, piso_out, piso_busy, piso_done;
    logic sram_serial_out;
    logic ce_n, we_n, oe_n;
    logic [4:0] addr;
    logic [31:0] wdata, rdata;
    logic [31:0] mem [0:31];
    int err_cnt = 0;
    logic piso_done_seen, clear_done_seen;
    logic [31:0] serial_cap_word;
    int serial_cap_cnt;
    logic clear_serial_cap;

    spi_top #(.CLK_DIV(4),.CPOL(1'b0),.CPHA(1'b0)) dut(.*);
    always #5 clk = ~clk;

    assign rdata = (!ce_n && !oe_n && we_n) ? mem[addr] : 32'h0;

    always @(posedge clk) begin
        if (rst_n && !ce_n && !we_n && !oe_n) begin
            err_cnt = err_cnt + 1;
            $error("[%0t] Bus contention: we_n and oe_n low",$time);
        end
        if (rst_n && !ce_n && !we_n && oe_n)
            mem[addr] <= wdata;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            piso_done_seen <= 1'b0;
            serial_cap_word <= 32'h0;
            serial_cap_cnt <= 0;
        end else begin
            if (clear_done_seen)
                piso_done_seen <= 1'b0;
            else if (piso_done)
                piso_done_seen <= 1'b1;

            if (clear_serial_cap) begin
                serial_cap_word <= 32'h0;
                serial_cap_cnt <= 0;
            end else if (piso_busy && (piso_shift || dut.auto_piso_shift) && serial_cap_cnt < 32) begin
                serial_cap_word <= {serial_cap_word[30:0],sram_serial_out};
                serial_cap_cnt <= serial_cap_cnt + 1;
            end
        end
    end

    task automatic send_byte(input logic [7:0] b,output logic [7:0] rx_out);
        bit got_rx;
        rx_out = 8'h00;
        got_rx = 1'b0;
        @(negedge clk);
        tx_data = b;
        tx_valid = 1'b1;
        do @(posedge clk); while (!tx_ready);
        @(negedge clk);
        tx_valid = 1'b0;
        while (busy) begin
            @(negedge clk);
            if (rx_valid && !got_rx) begin
                rx_out = rx_data;
                got_rx = 1'b1;
            end
        end
        @(negedge clk);
        if (rx_valid && !got_rx)
            rx_out = rx_data;
    endtask

    task automatic wait_ctrl_idle(input int max_cycles,input string tag);
        int c = 0;
        while (dut.sram_ctrl.state !== dut.sram_ctrl.S_IDLE && c < max_cycles) begin
            @(posedge clk);
            c++;
        end
        if (dut.sram_ctrl.state !== dut.sram_ctrl.S_IDLE) begin
            err_cnt++;
            $error("[%0t] %s: sram_ctrl still in state %0d after %0d cycles",$time,tag,dut.sram_ctrl.state,max_cycles);
        end
    endtask

    task automatic read_word_bidir(input logic [4:0] start_addr,output logic [31:0] word_out);
        logic [7:0] rx_b;
        send_byte(8'h03,rx_b);
        send_byte({3'b000,start_addr},rx_b);
        word_out = 32'h0;
        for (int i = 0; i < 4; i++) begin
            send_byte(8'h00,rx_b);
            word_out[i*8 +: 8] = rx_b;
        end
    endtask

    task automatic reset_and_check(input string tag);
        logic [31:0] w;
        #1 rst_n = 1'b0;
        repeat (3) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;
        repeat (3) @(posedge clk);

        if (dut.sram_ctrl.state !== dut.sram_ctrl.S_IDLE ||
            {ce_n,we_n,oe_n} !== 3'b111 || busy !== 1'b0) begin
            err_cnt++;
            $error("%s: not idle after reset; state=%0d controls=%b busy=%b",tag,dut.sram_ctrl.state,{ce_n,we_n,oe_n},busy);
        end

        mem[4] = 32'h1234_5678;
        read_word_bidir(5'd4,w);
        wait_ctrl_idle(500,tag);
        if (w !== 32'h1234_5678) begin
            err_cnt++;
            $error("%s: read after reset got %h",tag,w);
        end else begin
            $display("[%s] PASS",tag);
        end
    endtask

    initial begin
        logic [7:0] rx_b;
        logic [31:0] got_word, w_hi, w_lo;
        int piso_wait;

        for (int i = 0; i < 32; i++)
            mem[i] = 32'h0;

        rst_n = 0;
        bidir_en = 0;
        keep_cs = 0;
        tx_data = 0;
        tx_valid = 0;
        piso_load = 0;
        piso_in = 32'h0;
        piso_shift = 0;
        clear_done_seen = 0;
        clear_serial_cap = 0;

        repeat (4) @(posedge clk);
        rst_n = 1;
        repeat (2) @(posedge clk);

        // T1: Unidirectional SPI -> 4-byte assembler -> PISO
        bidir_en = 1'b0;
        @(negedge clk);
        clear_done_seen = 1'b1;
        clear_serial_cap = 1'b1;
        @(posedge clk);
        @(negedge clk);
        clear_done_seen = 1'b0;
        clear_serial_cap = 1'b0;

        send_byte(8'hFF,rx_b);
        send_byte(8'hEE,rx_b);
        send_byte(8'hCD,rx_b);
        send_byte(8'hAB,rx_b);

        piso_wait = 0;
        while (!piso_done_seen && piso_wait < 500) begin
            @(posedge clk);
            piso_wait++;
        end
        repeat (2) @(posedge clk);

        $display("[T1 PISO] captured=%0d bits word=%h",serial_cap_cnt,serial_cap_word);
        if (!piso_done_seen || serial_cap_cnt != 32 || serial_cap_word !== 32'hABCD_EEFF) begin
            err_cnt++;
            $error("T1 PISO mismatch: done=%b count=%0d word=%h",piso_done_seen,serial_cap_cnt,serial_cap_word);
        end

        // T2: Independent bidirectional SRAM-controller readback.
        bidir_en = 1'b1;
        mem[4] = 32'hABCD_EEFF;
        read_word_bidir(5'd4,got_word);
        repeat (16) @(posedge clk);
        wait_ctrl_idle(500,"T2");
        if (got_word !== 32'hABCD_EEFF) begin
            err_cnt++;
            $error("T2 bidir read mismatch: got=%h",got_word);
        end

        // T3: Zero-length burst.
        send_byte(8'h00,rx_b);
        send_byte(8'h02,rx_b);
        repeat (16) @(posedge clk);
        if (dut.sram_ctrl.state !== dut.sram_ctrl.S_IDLE) begin
            err_cnt++;
            $error("T3 zero burst not IDLE");
        end

        // T4: Manual PISO load and shift.
        @(negedge clk);
        clear_done_seen = 1'b1;
        clear_serial_cap = 1'b1;
        piso_in = 32'hA5A5_5A5A;
        piso_load = 1'b1;
        @(posedge clk);
        @(negedge clk);
        clear_done_seen = 1'b0;
        clear_serial_cap = 1'b0;
        piso_load = 1'b0;
        piso_shift = 1'b1;

        piso_wait = 0;
        while (!piso_done_seen && piso_wait < 64) begin
            @(posedge clk);
            piso_wait++;
        end
        @(negedge clk);
        piso_shift = 1'b0;

        if (!piso_done_seen) begin
            err_cnt++;
            $error("T4 PISO done not asserted");
        end
        if (serial_cap_cnt != 32 || serial_cap_word !== 32'hA5A5_5A5A) begin
            err_cnt++;
            $error("T4 PISO serial mismatch: cnt=%0d word=%h",serial_cap_cnt,serial_cap_word);
        end

        // T5: Two-word burst write, wrapping address 31 -> 0.
        send_byte(8'h04,rx_b);
        send_byte(8'd31,rx_b);
        send_byte(8'hCC,rx_b);
        send_byte(8'h33,rx_b);
        send_byte(8'hAA,rx_b);
        send_byte(8'h55,rx_b);
        send_byte(8'h11,rx_b);
        send_byte(8'h77,rx_b);
        send_byte(8'h66,rx_b);
        send_byte(8'h99,rx_b);
        repeat (16) @(posedge clk);
        wait_ctrl_idle(1000,"T5_WR");
        $display("[T5 DBG] mem[31]=%h mem[0]=%h",mem[31],mem[0]);

        read_word_bidir(5'd31,w_hi);
        wait_ctrl_idle(500,"T5_RD31");
        read_word_bidir(5'd0,w_lo);
        wait_ctrl_idle(500,"T5_RD0");

        if (w_hi !== 32'h55AA_33CC || w_lo !== 32'h9966_7711) begin
            err_cnt++;
            $error("T5 wrap mismatch: m31=%h m0=%h",w_hi,w_lo);
        end

        // T6: Two-word burst read, wrapping address 31 -> 0.
        $display("[T6] Two-word burst read");
        send_byte(8'h05,rx_b);
        send_byte(8'd31,rx_b);
        w_hi = 32'h0;
        w_lo = 32'h0;

        for (int i = 0; i < 4; i++) begin
            send_byte(8'h00,rx_b);
            w_hi[i*8 +: 8] = rx_b;
        end
        for (int i = 0; i < 4; i++) begin
            send_byte(8'h00,rx_b);
            w_lo[i*8 +: 8] = rx_b;
        end

        wait_ctrl_idle(500,"T6");
        if (w_hi !== 32'h55AA_33CC || w_lo !== 32'h9966_7711) begin
            err_cnt++;
            $error("T6 burst read mismatch: addr31=%h addr0=%h",w_hi,w_lo);
        end else begin
            $display("[T6] PASS: addr31=%h addr0=%h",w_hi,w_lo);
        end

        // T7: Mid-transaction reset recovery (command accepted, then reset).
        send_byte(8'h06,rx_b);
        @(negedge clk);
        rst_n = 1'b0;
        repeat (3) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;
        repeat (3) @(posedge clk);

        if (!ce_n || !we_n || !oe_n || busy ||
            dut.sram_ctrl.state !== dut.sram_ctrl.S_IDLE) begin
            err_cnt++;
            $error("T7 reset recovery failed");
        end else begin
            $display("[T7] PASS: reset recovery");
        end

        // T8: Reset during an active SRAM read.
        fork
            begin
                send_byte(8'h03,rx_b);
                send_byte(8'd4,rx_b);
            end
            begin
                fork
                    begin
                        @(negedge oe_n);
                        reset_and_check("T8");
                    end
                    begin
                        repeat (2000) @(posedge clk);
                        err_cnt++;
                        $error("T8: timeout waiting for SRAM read");
                    end
                join_any
                disable fork;
            end
        join

        // T9: Reset during an active SRAM write.
        mem[7] = 32'hDEAD_BEEF;
        fork
            begin
                send_byte(8'h02,rx_b);
                send_byte(8'd7,rx_b);
                repeat (4) send_byte(8'h5A,rx_b);
            end
            begin
                fork
                    begin
                        @(negedge we_n);
                        reset_and_check("T9");
                    end
                    begin
                        repeat (2000) @(posedge clk);
                        err_cnt++;
                        $error("T9: timeout waiting for SRAM write");
                    end
                join_any
                disable fork;
            end
        join

        if (mem[7] !== 32'hDEAD_BEEF) begin
            err_cnt++;
            $error("T9: interrupted write changed mem[7] to %h",mem[7]);
        end else begin
            $display("[T9] PASS: mem[7] unchanged");
        end

        // T10: Reset in the middle of a bidirectional SPI byte.
        fork
            begin
                send_byte(8'h03,rx_b);
            end
            begin
                repeat (30) @(posedge clk);
                if (busy !== 1'b1) begin
                    err_cnt++;
                    $error("T10: reset point is not inside a byte");
                end
                reset_and_check("T10");
            end
        join

        if (err_cnt == 0)
            $display("TOP TB PASSED (0 errors)");
        else
            $display("TOP TB FAILED (%0d errors)",err_cnt);

        $finish;
    end
endmodule
