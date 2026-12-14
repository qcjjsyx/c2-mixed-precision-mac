// E2 -> E3. Align registered products and compress before storing R_CSA.
module mac_align (
    input  wire clk, rst_n, i_en,
    input  wire [2:0] i_mode,
    input  wire i_mx,
    input  wire [575:0] i_prod,
    input  wire [111:0] i_q0,
    input  wire [63:0] i_q1,
    input  wire [15:0] i_nz_a, i_nz_b,
    input  wire [6:0] i_max_a,
    input  wire [3:0] i_max_b,
    output wire [143:0] o_rows_a, o_rows_b,
    output reg signed [9:0] o_e_a, o_e_b
);
    localparam [2:0] FP4 = 3'd0, FP8 = 3'd1, BF16 = 3'd2, FP16 = 3'd3,
                     INT4 = 3'd4, INT8 = 3'd5, INT16 = 3'd6;

    function paired;
        input [2:0] mode;
        begin
            paired = mode == FP16 || mode == INT16;
        end
    endfunction
    function two_groups;
        input [2:0] mode;
        begin
            two_groups = mode == FP4 || mode == FP8 || mode == INT4 || mode == INT8;
        end
    endfunction

    wire float_align = !i_mode[2] || i_mx;
    wire [511:0] tree_a, tree_b;
    genvar j;
    generate for (j = 0; j < 16; j = j+1) begin : lane
        mac_align_leaf #(.WIDE(j < 8)) route (
            .i_mode(i_mode), .i_prod(i_prod[j*36 +: 36]),
            .i_q0(i_q0[j*7 +: 7]), .i_q1(i_q1[j*4 +: 4]),
            .i_max_a(i_max_a), .i_max_b(i_max_b),
            .i_nz_a(i_nz_a[j]), .i_nz_b(i_nz_b[j]),
            .o_a(tree_a[j*32 +: 32]), .o_b(tree_b[j*32 +: 32])
        );
    end endgenerate

    mac_csa_bank tree_a_csa (
        .clk(clk), .rst_n(rst_n), .i_mode(i_mode),
        .i_en_lo(i_en), .i_en_hi(i_en && !paired(i_mode)),
        .i_leaves(tree_a), .o_rows(o_rows_a)
    );
    mac_csa_bank tree_b_csa (
        .clk(clk), .rst_n(rst_n), .i_mode(i_mode),
        .i_en_lo(i_en && i_mode != BF16 && i_mode != INT16),
        .i_en_hi(i_en && two_groups(i_mode)),
        .i_leaves(tree_b), .o_rows(o_rows_b)
    );

    wire signed [9:0] e_base_a = $signed({1'b0, i_max_a, 2'b00});
    wire signed [9:0] e_base_b = $signed({4'b0, i_max_b, 2'b00});
    reg signed [9:0] e_a, e_b;
    always @* begin
        e_a = 10'sd0;
        e_b = 10'sd0;
        case (i_mode)
            FP4: begin e_a = -10'sd2; e_b = -10'sd2; end
            FP8: begin e_a = e_base_a - 10'sd52; e_b = e_base_b - 10'sd52; end
            BF16: e_a = e_base_a - 10'sd279;
            FP16: e_a = e_base_a - 10'sd58;
            INT8: if (i_mx) begin e_a = -10'sd12; e_b = -10'sd12; end
            default: begin end
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            o_e_a <= 10'd0;
            o_e_b <= 10'd0;
        end else begin
            if (i_en && float_align) o_e_a <= e_a;
            if (i_en && float_align && two_groups(i_mode)) o_e_b <= e_b;
        end
    end
endmodule
