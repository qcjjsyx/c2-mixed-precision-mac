// Assemble a parameterized array of clusters and register the R_PROD slots.
module mac_mul_frontend #(
    parameter integer CLUSTER_COUNT = 8
) (
    input  wire                          clk,
    input  wire                          rst_n,
    input  wire                          i_en_mul,
    input  wire                          i_en_prod,
    input  wire [2:0]                    i_mode_mul,
    input  wire [2:0]                    i_mode_prod,
    input  wire [44*CLUSTER_COUNT-1:0]   i_a,
    input  wire [44*CLUSTER_COUNT-1:0]   i_b,
    output reg  [72*CLUSTER_COUNT-1:0]   o_prod,
    output reg  [14*CLUSTER_COUNT-1:0]   o_q0,
    output reg  [8*CLUSTER_COUNT-1:0]    o_q1,
    output reg  [2*CLUSTER_COUNT-1:0]    o_nz_a, o_nz_b,
    output reg  [6:0]                   o_max_a,
    output reg  [3:0]                   o_max_b
);
    localparam [2:0] FP4 = 3'd0, INT4 = 3'd4, FP8 = 3'd1, BF16 = 3'd2, FP16 = 3'd3, INT16 = 3'd6;

    wire [72*CLUSTER_COUNT-1:0] lane_prod;
    wire [36*CLUSTER_COUNT-1:0] pair_prod;
    wire [14*CLUSTER_COUNT-1:0] lane_q0;
    wire [8*CLUSTER_COUNT-1:0] lane_q1;
    wire [7*CLUSTER_COUNT-1:0] pair_q0;

    wire [2*CLUSTER_COUNT-1:0] lane_nz_a, lane_nz_b;
    wire [CLUSTER_COUNT-1:0] pair_nz;
    genvar j;
    generate for (j = 0; j < CLUSTER_COUNT; j = j + 1) begin : cluster
        mac_mul_cluster u_cluster (
            .clk(clk), .rst_n(rst_n), .i_en_mul(i_en_mul),
            .i_mode_mul(i_mode_mul), .i_mode_prod(i_mode_prod),
            .i_a(i_a[j*44 +: 44]), .i_b(i_b[j*44 +: 44]),
            .o_prod(lane_prod[j*72 +: 72]),
            .o_q0(lane_q0[j*14 +: 14]), .o_q1(lane_q1[j*8 +: 8]),
            .o_nz_a(lane_nz_a[j*2 +: 2]), .o_nz_b(lane_nz_b[j*2 +: 2]),
            .o_pair_nz(pair_nz[j]),
            .o_pair_prod(pair_prod[j*36 +: 36]), .o_pair_q0(pair_q0[j*7 +: 7])
        );
    end endgenerate

    // Wide elements contribute one product per cluster. Pack them into
    // the low CLUSTER_COUNT product slots before the R_PROD boundary.
    wire paired = (i_mode_prod == FP16 || i_mode_prod == INT16);
    localparam Q0_HALF = 7*CLUSTER_COUNT;
    wire [14*CLUSTER_COUNT-1:0] q0 = paired
        ? {{Q0_HALF{1'b0}}, pair_q0} : lane_q0;
    wire [2*CLUSTER_COUNT-1:0] nz_a = paired
        ? {{CLUSTER_COUNT{1'b0}}, pair_nz} : lane_nz_a;
    wire [6:0] max_a;
    wire [3:0] max_b;
    // The core has 16 lanes. Paired products occupy slots [7:0].
    mac_max_tree #(.Q_WIDTH(7)) max_tree_a (
        .i_q(q0), .i_nz(nz_a), .o_max(max_a), .o_nz()
    );
    mac_max_tree #(.Q_WIDTH(4)) max_tree_b (
        .i_q(lane_q1), .i_nz(lane_nz_b), .o_max(max_b), .o_nz()
    );
    wire exp_both = i_mode_prod == FP8 || i_mode_prod == BF16;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            o_q0 <= {(14*CLUSTER_COUNT){1'b0}};
            o_q1 <= {(8*CLUSTER_COUNT){1'b0}};
            o_nz_a <= {(2*CLUSTER_COUNT){1'b0}};
            o_nz_b <= {(2*CLUSTER_COUNT){1'b0}};
            o_max_a <= 7'd0;
            o_max_b <= 4'd0;
        end else begin
            if (i_en_prod && (exp_both || i_mode_prod == FP16)) begin
                o_q0[0 +: Q0_HALF] <= q0[0 +: Q0_HALF];
                o_nz_a[0 +: CLUSTER_COUNT] <= nz_a[0 +: CLUSTER_COUNT];
                o_max_a <= max_a;
            end
            if (i_en_prod && exp_both) begin
                o_q0[Q0_HALF +: Q0_HALF] <= q0[Q0_HALF +: Q0_HALF];
                o_nz_a[CLUSTER_COUNT +: CLUSTER_COUNT] <= nz_a[CLUSTER_COUNT +: CLUSTER_COUNT];
            end
            if (i_en_prod && i_mode_prod == FP8) begin
                o_q1 <= lane_q1;
                o_nz_b <= lane_nz_b;
                o_max_b <= max_b;
            end
        end
    end
    wire prod_32 = i_mode_prod != BF16 && i_mode_prod != FP16;
    wire prod_36 = i_mode_prod == FP4 || i_mode_prod == INT4;
    generate for (j = 0; j < 2*CLUSTER_COUNT; j = j+1) begin : product_slot
        wire [35:0] prod;
        if (j < CLUSTER_COUNT) begin : pair_or_lane
            assign prod = paired ? pair_prod[j*36 +: 36] : lane_prod[j*36 +: 36];
        end else begin : lane_only
            assign prod = lane_prod[j*36 +: 36];
        end
        wire en = i_en_prod && (j < CLUSTER_COUNT || !paired);
        always @(posedge clk or negedge rst_n) begin
            if (!rst_n) o_prod[j*36 +: 36] <= 36'd0;
            else begin
                if (en) o_prod[j*36 +: 21] <= prod[20:0];
                if (en && i_mode_prod != BF16) o_prod[j*36+21 +: 9] <= prod[29:21];
                if (en && prod_32) o_prod[j*36+30 +: 2] <= prod[31:30];
                if (en && prod_36) o_prod[j*36+32 +: 4] <= prod[35:32];
            end
        end
    end endgenerate
endmodule
