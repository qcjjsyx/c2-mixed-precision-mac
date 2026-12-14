// E3 -> E4. The fused multi-operand adder consumes the carry-save rows.
module mac_reduce (
    input wire clk, rst_n, i_en,
    input wire [2:0] i_mode,
    input wire i_mx,
    input wire [2:0] i_mode_out,
    input wire [143:0] i_rows_a, i_rows_b,
    input wire signed [9:0] i_e_a, i_e_b,
    input wire signed [8:0] i_h_a, i_h_b,
    output reg signed [9:0] o_e_a, o_e_b,
    output reg signed [8:0] o_h_a, o_h_b,
    output wire signed [40:0] o_n_a, o_n_b
);
    localparam [2:0] FP4 = 3'd0, FP8 = 3'd1, BF16 = 3'd2, FP16 = 3'd3,
                     INT4 = 3'd4, INT8 = 3'd5, INT16 = 3'd6;
    wire fp16 = i_mode == FP16;
    wire use_hi = !fp16 && i_mode != INT16;
    wire packed_four = i_mode == FP4 || i_mode == INT4;
    wire groups_two = packed_four || i_mode == INT8 || i_mode == FP8;
    wire flt = !i_mode[2] || i_mx;

    wire [40:0] a [0:3], merge_b [0:3];
    wire [35:0] b [0:3];
    genvar j;
    generate for (j = 0; j < 4; j = j+1) begin : operand
        wire [35:0] row_a = i_rows_a[j*36 +: 36];
        assign b[j] = i_rows_b[j*36 +: 36];
        // FP16's unsigned low limb carries naturally into the high limb.
        // The high limb is a signed 22-bit residue, shifted 19 bits in
        // a 41-bit sum. Truncation therefore supplies its sign exactly.
        assign a[j] = (j >= 2 && !use_hi) ? 41'd0 :
                      fp16 ? {19'd0, row_a[21:0]} : {5'd0, row_a};
        assign merge_b[j] = fp16 && j < 2 ? {b[j][21:0], 19'd0} :
                            packed_four ? {5'd0, b[j]} : 41'd0;
    end endgenerate

    wire [40:0] sum_a = a[0] + a[1] + a[2] + a[3] +
                        merge_b[0] + merge_b[1] + merge_b[2] + merge_b[3];
    wire [35:0] sum_b = b[0] + b[1] + b[2] + b[3];
    wire [40:0] next_a = i_mode == FP4 ? {27'd0, sum_a[13:0] ^ 14'h2000} :
                         i_mode == INT4 ? {28'd0, sum_a[12:0] ^ 13'h1000} : sum_a;
    wire [35:0] next_b = i_mode == FP4 ? {22'd0, sum_a[27:14]} :
                         i_mode == INT4 ? {23'd0, sum_a[25:13]} : sum_b;
    reg [40:0] r_a;
    reg [35:0] r_b;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_a <= 41'd0;
            r_b <= 36'd0;
            o_e_a <= 10'd0;
            o_e_b <= 10'd0;
            o_h_a <= 9'd0;
            o_h_b <= 9'd0;
        end else begin
            if (i_en) begin
                r_a[12:0] <= next_a[12:0];
                if (i_mode != INT4) r_a[13] <= next_a[13];
                if (!packed_four) r_a[19:14] <= next_a[19:14];
                if (!packed_four && i_mode != INT8) r_a[35:20] <= next_a[35:20];
                if (fp16) r_a[40:36] <= next_a[40:36];
                if (groups_two) begin
                    r_b[12:0] <= next_b[12:0];
                    if (i_mode != INT4) r_b[13] <= next_b[13];
                    if (!packed_four) r_b[19:14] <= next_b[19:14];
                    if (i_mode == FP8) r_b[35:20] <= next_b[35:20];
                end
                // R_MX already emits canonical zero from a zero coefficient.
                if (flt) o_e_a <= i_e_a;
                if (flt && groups_two) o_e_b <= i_e_b;
                if (i_mx) o_h_a <= i_h_a;
                if (i_mx && groups_two) o_h_b <= i_h_b;
            end
        end
    end

    assign o_n_a = i_mode_out == INT4 ? {{28{r_a[12]}}, r_a[12:0]} :
                   i_mode_out == FP4  ? {{27{r_a[13]}}, r_a[13:0]} :
                   i_mode_out == INT8 ? {{21{r_a[19]}}, r_a[19:0]} :
                   i_mode_out == FP16 ? r_a : {{5{r_a[35]}}, r_a[35:0]};
    assign o_n_b = i_mode_out == INT4 ? {{28{r_b[12]}}, r_b[12:0]} :
                   i_mode_out == FP4  ? {{27{r_b[13]}}, r_b[13:0]} :
                   i_mode_out == INT8 ? {{21{r_b[19]}}, r_b[19:0]} :
                                        {{5{r_b[35]}}, r_b};
endmodule
