// yoneda_tile_serial.v -- Serial variant: one int8 multiplier, 4 beats/op.
// Lane beats stream in (q_i, k_i, lane_en, last). Same monitoring outputs
// as yoneda_tile, at 1/4 throughput. Interface fits narrow pin budgets.
// gated_lane_cycles remains a proxy for stopped lanes, not power.
`default_nettype none
module yoneda_tile_serial_v2 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        valid_in,   // one lane beat
    input  wire        last,       // final beat of the op
    input  wire signed [7:0] q_i,
    input  wire signed [7:0] k_i,
    input  wire        lane_en,    // 0 = this lane gated
    input  wire [3:0]  mon_sel,
    output reg         valid_out,
    output reg  signed [17:0] score,
    output reg  [1:0]  dominant,
    output reg         dominant_valid,
    output wire [7:0]  mon_data
);
    wire signed [7:0] q_g = lane_en ? q_i : 8'sd0;
    wire signed [15:0] prod = q_g * k_i;
    wire [16:0] aprod = prod[15] ? -prod : prod;

    reg signed [17:0] acc;
    reg [1:0]  beat;          // lane index within op
    reg [1:0]  dom_run;
    reg [16:0] best_run;
    reg        any_active;
    reg [2:0]  gated_run;

    wire signed [17:0] acc_next = acc + prod;
    wire new_best = lane_en && (aprod > best_run);
    wire [1:0] dom_next = new_best ? beat : dom_run;
    wire [16:0] best_next = new_best ? aprod : best_run;
    // First active lane wins ties incl. all-zero contributions:
    wire [1:0] dom_final = (!any_active && lane_en && best_next == 17'd0)
                           ? beat : dom_next;

    wire signed [17:0] shifted = acc_next >>> 8;
    wire sat_c = (shifted > 18'sd127) || (shifted < -18'sd128);
    wire signed [7:0] scaled_c = (shifted > 18'sd127) ? 8'sd127 :
                                 (shifted < -18'sd128) ? -8'sd128 :
                                 shifted[7:0];

    reg [15:0] op_count, gated_lane_cycles, sat_count;
    // v2 observation: dominant histogram, per-lane gated counts (8b sat),
    // last-4 dominant history (2b each, newest in [1:0])
    reg [7:0] dom_hist0, dom_hist1, dom_hist2, dom_hist3;
    reg [7:0] gated0, gated1, gated2, gated3;
    reg [7:0] dom_history;
    reg signed [7:0] last_scaled;
    reg [3:0] last_mask_run, last_mask;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_out <= 1'b0; score <= 18'sd0;
            dominant <= 2'd0; dominant_valid <= 1'b0;
            acc <= 18'sd0; beat <= 2'd0; dom_run <= 2'd0;
            best_run <= 17'd0; any_active <= 1'b0; gated_run <= 3'd0;
            op_count <= 16'd0; gated_lane_cycles <= 16'd0; sat_count <= 16'd0;
            last_scaled <= 8'sd0; last_mask_run <= 4'd0; last_mask <= 4'd0;
            dom_hist0 <= 8'd0; dom_hist1 <= 8'd0; dom_hist2 <= 8'd0; dom_hist3 <= 8'd0;
            gated0 <= 8'd0; gated1 <= 8'd0; gated2 <= 8'd0; gated3 <= 8'd0;
            dom_history <= 8'd0;
        end else begin
            valid_out <= 1'b0;
            if (valid_in) begin
                last_mask_run[beat] <= lane_en;
                if (!lane_en) begin
                    case (beat)
                        2'd0: gated0 <= (gated0==8'hff)?8'hff:gated0+8'd1;
                        2'd1: gated1 <= (gated1==8'hff)?8'hff:gated1+8'd1;
                        2'd2: gated2 <= (gated2==8'hff)?8'hff:gated2+8'd1;
                        2'd3: gated3 <= (gated3==8'hff)?8'hff:gated3+8'd1;
                    endcase
                end
                if (last) begin
                    valid_out <= 1'b1;
                    score <= acc_next;
                    dominant <= (any_active || lane_en) ? dom_final : 2'd3;
                    dominant_valid <= any_active || lane_en;
                    op_count <= op_count + 16'd1;
                    gated_lane_cycles <= gated_lane_cycles
                        + {13'd0, gated_run} + (lane_en ? 16'd0 : 16'd1);
                    sat_count <= sat_count + (sat_c ? 16'd1 : 16'd0);
                    last_scaled <= scaled_c;
                    last_mask <= {lane_en, last_mask_run[2:0]};
                    dom_history <= {dom_history[5:0],
                        (any_active || lane_en) ? dom_final : 2'd3};
                    if (any_active || lane_en) begin
                        case (dom_final)
                            2'd0: dom_hist0 <= (dom_hist0==8'hff)?8'hff:dom_hist0+8'd1;
                            2'd1: dom_hist1 <= (dom_hist1==8'hff)?8'hff:dom_hist1+8'd1;
                            2'd2: dom_hist2 <= (dom_hist2==8'hff)?8'hff:dom_hist2+8'd1;
                            2'd3: dom_hist3 <= (dom_hist3==8'hff)?8'hff:dom_hist3+8'd1;
                        endcase
                    end
                    acc <= 18'sd0; beat <= 2'd0; dom_run <= 2'd0;
                    best_run <= 17'd0; any_active <= 1'b0; gated_run <= 3'd0;
                    last_mask_run <= 4'd0;
                end else begin
                    acc <= acc_next;
                    beat <= beat + 2'd1;
                    dom_run <= (!any_active && lane_en && best_next == 17'd0)
                               ? beat : dom_next;
                    best_run <= best_next;
                    any_active <= any_active || lane_en;
                    gated_run <= gated_run + (lane_en ? 3'd0 : 3'd1);
                end
            end
        end
    end

    function [3:0] nib(input [7:0] v); nib = (v>8'd15)?4'd15:v[3:0]; endfunction
    assign mon_data = (mon_sel == 4'd0) ? op_count[7:0] :
                      (mon_sel == 4'd1) ? op_count[15:8] :
                      (mon_sel == 4'd2) ? gated_lane_cycles[7:0] :
                      (mon_sel == 4'd3) ? gated_lane_cycles[15:8] :
                      (mon_sel == 4'd4) ? sat_count[7:0] :
                      (mon_sel == 4'd5) ? sat_count[15:8] :
                      (mon_sel == 4'd6) ? last_scaled :
                      (mon_sel == 4'd7) ? {dominant_valid, dominant, last_mask, 1'b0} :
                      (mon_sel == 4'd8) ? dom_hist0 :
                      (mon_sel == 4'd9) ? dom_hist1 :
                      (mon_sel == 4'd10) ? dom_hist2 :
                      (mon_sel == 4'd11) ? dom_hist3 :
                      (mon_sel == 4'd12) ? dom_history :
                      (mon_sel == 4'd13) ? {nib(gated1), nib(gated0)} :
                      (mon_sel == 4'd14) ? {nib(gated3), nib(gated2)} :
                      score[17:10];
endmodule
`default_nettype wire
