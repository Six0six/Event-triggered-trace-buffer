`timescale 1ns / 1ps

module tb;

    reg        clk;
    reg        rst;
    reg        arm;
    reg  [7:0] events;
    reg  [7:0] trig_mask;
    reg  [7:0] trig_pattern;
    reg  [3:0] post_samples;
    reg        rd_en;
    wire [7:0] rd_data;
    wire       capture_done;

    integer i;
    reg [7:0] captured [0:15];

    trace_recorder_top dut (
        .clk          (clk),
        .rst          (rst),
        .arm          (arm),
        .events       (events),
        .trig_mask    (trig_mask),
        .trig_pattern (trig_pattern),
        .post_samples (post_samples),
        .rd_en        (rd_en),
        .rd_data      (rd_data),
        .capture_done (capture_done)
    );

    initial clk = 0;
    always #5 clk = ~clk;

    initial begin
        $dumpfile("dump.vcd");
        $dumpvars(0, tb);

        rst          = 1;
        arm          = 0;
        events       = 8'h00;
        trig_mask    = 8'hFF;
        trig_pattern = 8'hEE;
        post_samples = 4'd3;
        rd_en        = 0;

        repeat (2) @(negedge clk);
        rst = 0;

        @(negedge clk);
        arm = 1;
        @(negedge clk);
        arm = 0;

        for (i = 0; i < 20; i = i + 1) begin
            events = 8'h10 + i[7:0];
            @(negedge clk);
        end

        events = 8'hEE; @(negedge clk);
        events = 8'hA1; @(negedge clk);
        events = 8'hA2; @(negedge clk);
        events = 8'hA3; @(negedge clk);

        events = 8'h99;
        repeat (3) @(negedge clk);

        if (!capture_done) begin
            $display("FAIL: capture_done did not go high!");
            $finish;
        end

        $display("\n--- Chronological Trace Readout ---");
        for (i = 0; i < 16; i = i + 1) begin
            captured[i] = rd_data;
            $display("Slot %02d : 0x%02h", i, rd_data);
            rd_en = 1;
            @(negedge clk);
        end
        rd_en = 0;

        if (captured[12] == 8'hEE &&
            captured[13] == 8'hA1 &&
            captured[14] == 8'hA2 &&
            captured[15] == 8'hA3) begin
            $display("\nALL TESTS PASSED! Your trace recorder works.\n");
        end else begin
            $display("\nCHECK FAILED: Expected EE, A1, A2, A3 at slots 12..15.\n");
        end

        $finish;
    end

endmodule
