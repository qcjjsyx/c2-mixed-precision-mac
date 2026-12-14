// Fixed-latency forward datapath. Input is registered at E0 and R_MX at E5.
module mac_forward (
    input  wire         clk,
    input  wire         rst_n,
    input  wire [351:0] i_a_fields,
    input  wire [351:0] i_b_fields,
    input  wire [2:0]   i_mode,
    input  wire         i_mx,
    input  wire [15:0]  i_scale_a,
    input  wire [15:0]  i_scale_b,
    input  wire [1:0]   i_ctx,
    input  wire         i_first,
    input  wire         i_last,
    input  wire         i_valid,
    output wire [7:0]   o_meta,
    output wire         o_valid,
    output wire         o_pipe_empty,
    output wire [50:0] o_val_v0,
    output wire [50:0] o_val_v1
);
    localparam [2:0] FP16 = 3'd3, INT16 = 3'd6;
    wire en_odd = i_valid && !(i_mode == FP16 || i_mode == INT16);

    // r_valid[j] and r_meta[j] correspond to registered stages E0 through E5.
    reg [5:0] r_valid;
    reg [7:0] r_meta [0:5];
    reg [351:0] r_a, r_b;
    reg signed [8:0] r_h_a [0:3];
    reg signed [8:0] r_h_b [0:3];

    function signed [9:0] scale_sum;
        input [7:0] a, b;
        begin
            scale_sum = $signed({2'b0, a}) + $signed({2'b0, b}) - 10'sd254;
        end
    endfunction

    // All legal MX modes have two active groups.
    wire signed [9:0] h_wide_a = scale_sum(i_scale_a[7:0], i_scale_b[7:0]);
    wire signed [9:0] h_wide_b = scale_sum(i_scale_a[15:8], i_scale_b[15:8]);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_valid <= 6'd0;
            r_meta[0] <= 8'd0;
            r_h_a[0] <= 9'd0;
            r_h_b[0] <= 9'd0;
        end else begin
            r_valid <= {r_valid[4:0], i_valid};
            if (i_valid) begin
                r_meta[0] <= {i_mode, i_mx, i_ctx, i_first, i_last};
            end
            if (i_valid && i_mx) begin
                r_h_a[0] <= h_wide_a[8:0];
                r_h_b[0] <= h_wide_b[8:0];
            end
        end
    end

    wire [4:0] advance = {5{rst_n}} & r_valid[4:0];
    genvar j;
    generate
        // Paired modes broadcast the even lane inside each multiplier cluster.
        for (j = 0; j < 16; j = j+1) begin : input_lane
            wire en = (j % 2 == 0) ? i_valid : en_odd;
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    r_a[j*22 +: 22] <= 22'd0;
                    r_b[j*22 +: 22] <= 22'd0;
                end else if (en) begin
                    r_a[j*22 +: 22] <= i_a_fields[j*22 +: 22];
                    r_b[j*22 +: 22] <= i_b_fields[j*22 +: 22];
                end
            end
        end
        for (j = 1; j <= 5; j = j+1) begin : metadata
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) r_meta[j] <= 8'd0;
                else if (advance[j-1]) r_meta[j] <= r_meta[j-1];
            end
        end
        for (j = 1; j <= 3; j = j+1) begin : scale
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    r_h_a[j] <= 9'd0;
                    r_h_b[j] <= 9'd0;
                end else if (advance[j-1] && r_meta[j-1][4]) begin
                    r_h_a[j] <= r_h_a[j-1];
                    r_h_b[j] <= r_h_b[j-1];
                end
            end
        end
    endgenerate

    wire [575:0] prod;
    wire [143:0] rows_a, rows_b;
    wire [15:0] nz_a, nz_b;
    wire [6:0] max_a;
    wire [3:0] max_b;
    wire [111:0] q0;
    wire [63:0] q1;
    wire signed [9:0] align_e_a, align_e_b, sum_e_a, sum_e_b;
    wire signed [8:0] sum_h_a, sum_h_b;
    wire signed [40:0] n_a, n_b;
    mac_mul_frontend #(.CLUSTER_COUNT(8)) mul (
        .clk(clk), .rst_n(rst_n), .i_en_mul(advance[0]), .i_en_prod(advance[1]),
        .i_mode_mul(r_meta[0][7:5]), .i_mode_prod(r_meta[1][7:5]),
        .i_a(r_a), .i_b(r_b), .o_prod(prod), .o_q0(q0), .o_q1(q1),
        .o_nz_a(nz_a), .o_nz_b(nz_b), .o_max_a(max_a), .o_max_b(max_b)
    );
    mac_align align (
        .clk(clk), .rst_n(rst_n), .i_en(advance[2]),
        .i_mode(r_meta[2][7:5]), .i_mx(r_meta[2][4]),
        .i_prod(prod), .i_q0(q0), .i_q1(q1),
        .i_nz_a(nz_a), .i_nz_b(nz_b), .i_max_a(max_a), .i_max_b(max_b),
        .o_rows_a(rows_a), .o_rows_b(rows_b), .o_e_a(align_e_a), .o_e_b(align_e_b)
    );
    mac_reduce reduce (
        .clk(clk), .rst_n(rst_n), .i_en(advance[3]),
        .i_mode(r_meta[3][7:5]), .i_mx(r_meta[3][4]), .i_mode_out(r_meta[4][7:5]),
        .i_rows_a(rows_a), .i_rows_b(rows_b),
        .i_e_a(align_e_a), .i_e_b(align_e_b), .i_h_a(r_h_a[3]), .i_h_b(r_h_b[3]),
        .o_n_a(n_a), .o_n_b(n_b), .o_e_a(sum_e_a), .o_e_b(sum_e_b),
        .o_h_a(sum_h_a), .o_h_b(sum_h_b)
    );
    mac_mx mx (
        .clk(clk), .rst_n(rst_n), .i_en(advance[4]), .i_mode(r_meta[4][7:5]), .i_mx(r_meta[4][4]),
        .i_n_a(n_a), .i_n_b(n_b), .i_e_a(sum_e_a), .i_e_b(sum_e_b),
        .i_h_a(sum_h_a), .i_h_b(sum_h_b),
        .o_val_a(o_val_v0), .o_val_b(o_val_v1)
    );

    assign o_meta = r_meta[5];
    assign o_valid = r_valid[5];
    assign o_pipe_empty = (r_valid == 6'd0);
endmodule
