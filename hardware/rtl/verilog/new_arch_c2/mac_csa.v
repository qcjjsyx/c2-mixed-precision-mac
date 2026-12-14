// A 4:2 compressor is two local full adders per bit. The first carry
// advances one bit into the second full adder, with no ripple carry.
module mac_csa4 #(
    parameter W = 36
) (
    input  wire [W-1:0] i_a, i_b, i_c, i_d,
    output wire [W-1:0] o_s, o_c
);
    wire [W:0] c1, c2;
    assign c1[0] = 1'b0;
    assign c2[0] = 1'b0;
    assign o_c = c2[W-1:0];
    genvar j;
    generate for (j = 0; j < W; j = j+1) begin : bit_column
        wire sum;
        assign {c1[j+1], sum} = i_a[j] + i_b[j] + i_c[j];
        assign {c2[j+1], o_s[j]} = sum + i_d[j] + c1[j];
    end endgenerate
endmodule

// R_CSA: 16 signed or zero-extended leaves become four rows modulo
// 2**36. Narrow formats retain only the bits needed by R_SUM.
module mac_csa_bank (
    input  wire clk, rst_n,
    input  wire i_en_lo, i_en_hi,
    input  wire [2:0] i_mode,
    input  wire [511:0] i_leaves,
    output reg  [143:0] o_rows
);
    localparam [2:0] FP4 = 3'd0, FP8 = 3'd1, BF16 = 3'd2, FP16 = 3'd3,
                     INT4 = 3'd4, INT16 = 3'd6;
    wire full = i_mode == FP8 || i_mode == BF16 || i_mode == INT16;
    wire packed_four = i_mode == FP4 || i_mode == INT4;
    wire [35:0] leaves [0:15];
    wire [35:0] s [0:3], c [0:3];
    genvar j, k;
    generate
        for (j = 0; j < 16; j = j+1) begin : extend
            assign leaves[j] = {{4{i_leaves[j*32+31]}}, i_leaves[j*32 +: 32]};
        end
        for (j = 0; j < 4; j = j+1) begin : first
            mac_csa4 comp (
                .i_a(leaves[4*j]), .i_b(leaves[4*j+1]),
                .i_c(leaves[4*j+2]), .i_d(leaves[4*j+3]),
                .o_s(s[j]), .o_c(c[j])
            );
        end
        for (j = 0; j < 2; j = j+1) begin : second
            wire en = j == 0 ? i_en_lo : i_en_hi;
            wire [71:0] rows;
            mac_csa4 comp (
                .i_a(s[2*j]), .i_b(c[2*j]), .i_c(s[2*j+1]), .i_d(c[2*j+1]),
                .o_s(rows[35:0]), .o_c(rows[71:36])
            );
            for (k = 0; k < 2; k = k+1) begin : save
                localparam OFFSET = 72*j+36*k;
                always @(posedge clk or negedge rst_n) begin
                    if (!rst_n) o_rows[OFFSET +: 36] <= 36'd0;
                    else if (en) begin
                        o_rows[OFFSET +: 20] <= rows[36*k +: 20];
                        if (full || packed_four || i_mode == FP16)
                            o_rows[OFFSET+20 +: 2] <= rows[36*k+20 +: 2];
                        if (full || packed_four)
                            o_rows[OFFSET+22 +: 4] <= rows[36*k+22 +: 4];
                        if (full || i_mode == FP4)
                            o_rows[OFFSET+26 +: 2] <= rows[36*k+26 +: 2];
                        if (full) o_rows[OFFSET+28 +: 8] <= rows[36*k+28 +: 8];
                    end
                end
            end
        end
    endgenerate
endmodule
