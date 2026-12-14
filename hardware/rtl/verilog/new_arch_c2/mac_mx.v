module mac_mx (
    input  wire clk,
    input  wire rst_n,
    input  wire i_en,
    input  wire [2:0] i_mode,
    input  wire i_mx,
    input  wire signed [40:0] i_n_a,
    input  wire signed [40:0] i_n_b,
    input  wire signed [9:0] i_e_a,
    input  wire signed [9:0] i_e_b,
    input  wire signed [8:0] i_h_a,
    input  wire signed [8:0] i_h_b,
    output reg [50:0] o_val_a,
    output reg [50:0] o_val_b
);
    localparam [2:0] FP4 = 3'd0, FP8 = 3'd1, INT4 = 3'd4, INT8 = 3'd5;
    function two_groups;
        input [2:0] mode;
        begin
            two_groups = mode == FP4 || mode == FP8 || mode == INT4 || mode == INT8;
        end
    endfunction
    wire is_float = !i_mode[2] || i_mx;
    // The scale registers retain their prior MX values in ordinary modes.
    wire signed [8:0] eff_h_a = i_mx ? i_h_a : 9'sd0;
    wire signed [8:0] eff_h_b = i_mx ? i_h_b : 9'sd0;
    wire [50:0] val_a, val_b;
    mac_mx_lane lane_a (
        .i_float(is_float), .i_n(i_n_a), .i_e(i_e_a), .i_h(eff_h_a), .o_val(val_a)
    );
    mac_mx_lane lane_b (
        .i_float(is_float), .i_n(i_n_b), .i_e(i_e_b), .i_h(eff_h_b), .o_val(val_b)
    );
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            o_val_a <= 51'd0;
            o_val_b <= 51'd0;
        end else begin
            if (i_en) o_val_a <= val_a;
            if (i_en && two_groups(i_mode)) o_val_b <= val_b;
        end
    end
endmodule
