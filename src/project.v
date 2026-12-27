// tt_um_chyobichan_yoneda_tile -- Tiny Tapeout wrapper for yoneda_tile_serial
// (Yoneda x Transformer AI kit, stage 1: monitoring dot-product tile)
//
// Pin assignment:
//   ui_in[7:0]   data byte in (q_i or k_i, selected by uio_in[1])
//   uio_in[0]    write strobe (rising edge loads ui_in)
//   uio_in[1]    0 = load q_i, 1 = load k_i and fire the lane beat
//   uio_in[2]    lane_en for the beat fired by the k_i write (0 = gated)
//   uio_in[3]    output select: 0 = score byte, 1 = monitor byte
//   uio_in[6:4]  mon_sel low bits; monitor page (bit3) is latched from
//                uio_in[2] at each q write. Score mode: uio_in[6]=high byte
//   uo_out[7:0]  selected output byte
//   uio_out[7]   valid_out (1 cycle, after the 4th beat)
//   uio_oe       8'b1000_0000 (only uio[7] is an output)
//
// Protocol: for each of 4 lanes: write q (strobe, sel=0), then write k
// (strobe, sel=1, lane_en set). The 4th k write completes the op;
// valid_out pulses next cycle and score/monitor bytes can be read.
`default_nettype none
module tt_um_chyobichan_yoneda_tile (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);
    reg        strobe_d;
    reg [7:0]  q_reg;
    reg [1:0]  beat_count;
    reg        beat_valid;
    reg signed [7:0] beat_q, beat_k;
    reg        beat_en, beat_last;
    reg        mon_page;  // set from uio_in[2] on q writes

    wire strobe_rise = uio_in[0] & ~strobe_d;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            strobe_d <= 1'b0; q_reg <= 8'd0; beat_count <= 2'd0;
            beat_valid <= 1'b0; beat_q <= 8'sd0; beat_k <= 8'sd0;
            beat_en <= 1'b0; beat_last <= 1'b0; mon_page <= 1'b0;
        end else begin
            strobe_d <= uio_in[0];
            beat_valid <= 1'b0;
            if (strobe_rise && ena) begin
                if (!uio_in[1]) begin
                    q_reg <= ui_in;
                    mon_page <= uio_in[2];
                end else begin
                    beat_valid <= 1'b1;
                    beat_q <= q_reg;
                    beat_k <= ui_in;
                    beat_en <= uio_in[2];
                    beat_last <= (beat_count == 2'd3);
                    beat_count <= beat_count + 2'd1;
                end
            end
        end
    end

    wire        core_valid;
    wire signed [17:0] score;
    wire [1:0]  dominant;
    wire        dominant_valid;
    wire [7:0]  mon_data;

    yoneda_tile_serial_v2 core (
        .clk(clk), .rst_n(rst_n),
        .valid_in(beat_valid), .last(beat_last),
        .q_i(beat_q), .k_i(beat_k), .lane_en(beat_en),
        .mon_sel({mon_page, uio_in[6:4]}),
        .valid_out(core_valid), .score(score),
        .dominant(dominant), .dominant_valid(dominant_valid),
        .mon_data(mon_data)
    );

    wire [7:0] score_byte = uio_in[6] ? score[15:8] : score[7:0];
    assign uo_out  = uio_in[3] ? mon_data : score_byte;
    assign uio_out = {core_valid, 7'b0000000};
    assign uio_oe  = 8'b10000000;

    wire _unused = &{ena, uio_in[7], dominant, dominant_valid, score[17:16], 1'b0};
endmodule
`default_nettype wire
