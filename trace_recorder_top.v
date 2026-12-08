module trace_recorder_top (
    input  wire       clk,
    input  wire       rst,
    input  wire       arm,
    input  wire [7:0] events,
    input  wire [7:0] trig_mask,
    input  wire [7:0] trig_pattern,
    input  wire [3:0] post_samples,
    input  wire       rd_en,
    output wire [7:0] rd_data,
    output wire       capture_done
);

    wire trig_hit;
    assign trig_hit = (trig_mask != 8'h00) && ((events & trig_mask) == (trig_pattern & trig_mask));

    localparam [1:0] IDLE         = 2'd0,
                     ARMED        = 2'd1,
                     POST_CAPTURE = 2'd2,
                     READOUT      = 2'd3;

    reg [1:0] state;
    reg [3:0] post_cnt;

    always @(posedge clk) begin
        if (rst) begin
            state    <= IDLE;
            post_cnt <= 4'd0;
        end else begin
            case (state)
                IDLE: begin
                    if (arm) begin
                        state <= ARMED;
                    end
                end

                ARMED: begin
                    if (trig_hit) begin
                        if (post_samples == 4'd0) begin
                            state <= READOUT;
                        end else begin
                            post_cnt <= post_samples;
                            state    <= POST_CAPTURE;
                        end
                    end
                end

                POST_CAPTURE: begin
                    if (post_cnt == 4'd1) begin
                        post_cnt <= 4'd0;
                        state    <= READOUT;
                    end else begin
                        post_cnt <= post_cnt - 4'd1;
                    end
                end

                READOUT: begin
                    state <= READOUT;
                end

                default: begin
                    state <= IDLE;
                end
            endcase
        end
    end

    assign capture_done = (state == READOUT);

    reg [7:0] mem [0:15];
    reg [3:0] wr_ptr;
    reg       wrapped;

    wire wr_en;
    assign wr_en = (state == ARMED) || (state == POST_CAPTURE);

    always @(posedge clk) begin
        if (rst) begin
            wr_ptr  <= 4'd0;
            wrapped <= 1'b0;
        end else if (wr_en) begin
            mem[wr_ptr] <= events;
            wr_ptr      <= wr_ptr + 4'd1;
            if (wr_ptr == 4'd15) begin
                wrapped <= 1'b1;
            end
        end
    end

    reg  [3:0] rd_ptr;
    wire [3:0] next_wr_ptr;
    assign next_wr_ptr = wr_en ? (wr_ptr + 4'd1) : wr_ptr;

    always @(posedge clk) begin
        if (rst) begin
            rd_ptr <= 4'd0;
        end else if (state != READOUT) begin
            rd_ptr <= wrapped ? next_wr_ptr : 4'd0;
        end else if (rd_en) begin
            rd_ptr <= rd_ptr + 4'd1;
        end
    end

    wire [127:0] mem_flat;
    assign mem_flat = {mem[15], mem[14], mem[13], mem[12],
                       mem[11], mem[10], mem[9],  mem[8],
                       mem[7],  mem[6],  mem[5],  mem[4],
                       mem[3],  mem[2],  mem[1],  mem[0]};

    assign rd_data = mem_flat[{rd_ptr, 3'b000} +: 8];

endmodule
