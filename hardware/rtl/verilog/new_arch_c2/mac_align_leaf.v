// Keep the v1 32/38-bit alignment. Narrow formats encode each leaf modulo
// the width recovered at the last sum (20, 22, 26 or 28 bits).
module mac_align_leaf #(
    parameter WIDE = 1
) (
    input  wire [2:0]  i_mode,
    input  wire [35:0] i_prod,
    input  wire [6:0]  i_q0, i_max_a,
    input  wire [3:0]  i_q1, i_max_b,
    input  wire        i_nz_a, i_nz_b,
    output reg  [31:0] o_a, o_b
);
    localparam [2:0] FP4 = 3'd0, FP8 = 3'd1, BF16 = 3'd2, FP16 = 3'd3,
                     INT4 = 3'd4, INT8 = 3'd5, INT16 = 3'd6;

    localparam A_WIDTH = WIDE ? 38 : 32;

    wire use_a = (i_mode == FP8 || i_mode == BF16 || (WIDE && i_mode == FP16)) && i_nz_a;
    wire use_b = i_mode == FP8 && i_nz_b;
    wire [6:0] diff_a = use_a ? (i_max_a - i_q0) : 7'd0;
    wire [3:0] diff_b = use_b ? (i_max_b - i_q1) : 4'd0;
    reg signed [A_WIDTH-1:0] shift_in_a;
    wire signed [31:0] shift_in_b = use_b ? {i_prod[31:16], 16'd0} : 32'sd0;

    always @* begin
        if (!use_a) shift_in_a = {A_WIDTH{1'b0}};
        else case (i_mode)
            FP8:  shift_in_a = $signed({i_prod[15:0], 16'd0});
            BF16: shift_in_a = $signed({i_prod[20:0], 11'd0});
            FP16: shift_in_a = $signed({i_prod[29:0], 8'd0});
            default: shift_in_a = {A_WIDTH{1'b0}};
        endcase
    end

    // Only shift within the word. Greater distances use signed fill.
    wire signed [A_WIDTH-1:0] aligned_a;
    if (WIDE) begin : wide_shift
        wire far_a = diff_a >= 7'd10;
        assign aligned_a = far_a ? $signed({38{shift_in_a[37]}}) : (shift_in_a >>> {diff_a[3:0], 2'b00});
    end else begin : narrow_shift
        wire far_a = |diff_a[6:3];
        assign aligned_a = far_a ? $signed({32{shift_in_a[31]}}) : (shift_in_a >>> {diff_a[2:0], 2'b00});
    end
    wire far_b = diff_b[3];
    wire signed [31:0] aligned_b = far_b ? $signed({32{shift_in_b[31]}}) : (shift_in_b >>> {diff_b[2:0], 2'b00});
    wire [37:0] wide_a = $signed(aligned_a);
    wire [8:0] p0 = i_prod[8:0], p1 = i_prod[17:9];
    wire [8:0] p2 = i_prod[26:18], p3 = i_prod[35:27];
    always @* begin
        o_a = 32'd0;
        o_b = 32'd0;
        case (i_mode)
            FP4: begin
                o_a = {4'd0, {5{p2[8]}}, p2[8:0], 5'd0, (p0[8:0] ^ 9'h100)};
                o_b = {4'd0, {5{p3[8]}}, p3[8:0], 5'd0, (p1[8:0] ^ 9'h100)};
            end
            INT4: begin
                o_a = {6'd0, {5{p2[7]}}, p2[7:0], 5'd0, (p0[7:0] ^ 8'h80)};
                o_b = {6'd0, {5{p3[7]}}, p3[7:0], 5'd0, (p1[7:0] ^ 8'h80)};
            end
            FP8: begin
                o_a = aligned_a[31:0];
                o_b = aligned_b;
            end
            BF16: o_a = aligned_a[31:0];
            FP16: if (WIDE) begin
                o_a = {13'd0, wide_a[18:0]};
                o_b = {10'd0, {3{wide_a[37]}}, wide_a[37:19]};
            end
            INT8: begin
                o_a = {12'd0, {4{i_prod[15]}}, i_prod[15:0]};
                o_b = {12'd0, {4{i_prod[31]}}, i_prod[31:16]};
            end
            INT16: if (WIDE) o_a = i_prod[31:0];
            default: begin end
        endcase
    end

endmodule
