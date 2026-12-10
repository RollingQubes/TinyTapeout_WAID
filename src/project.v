// SoC-01 | System on Community | Workshop cube | Verilog-2005
// Paste into project.v in the Conway preset. Compact VGA timing is built in.
// Eight switches drive paired sites on a 4 x 4 isometric grid.
// Hold all eight for 40 generations to trigger depletion (about 8 seconds).
// Reset with all switches off to restart. CHAIN_LAYOUT selects the chain.
// Universe 25 inspires the growth and decline. Finite supply is an artistic rule.
// https://doi.org/10.1177/00359157730661P202
`default_nettype none

module tt_um_RollingQube_WAID #(
    parameter CHAIN_LAYOUT = 1'b0
)(
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out, uio_oe,
    input  wire ena, clk, rst_n
);
    wire [9:0] x, y;
    wire hsync, vsync, visible;
    soc01_vga timing (
        .clk(clk), .reset(~rst_n), .hsync(hsync), .vsync(vsync),
        .display_on(visible), .hpos(x), .vpos(y)
    );
    assign uio_out = 8'b0;
    assign uio_oe = 8'b0;
    wire _unused = &{ena, uio_in};

    reg [3:0] frame_count;
    wire frame_start = y==10'd480 && !(|x[9:4]);
    wire frame = frame_start && !(|x[3:0]);
    wire rotate_tiles = frame_start && frame_count==0 &&
                        (x[3] ^ (|x[2:0]));
    wire step = frame && frame_count == 4'd11;
    reg [7:0] input_meta, input_sync, taps;
    wire [7:0] touch = input_sync | taps;

    always @(posedge clk) begin
        if (!rst_n) begin
            frame_count <= 0;
            taps <= 0;
        end else begin
            if (frame) frame_count <= step ? 4'd0 : frame_count + 1'b1;
            // The early edge is already included in touch via input_sync.
            taps <= (step ? 8'b0 : taps) | (input_meta & ~input_sync);
        end
    end
    always @(posedge clk) begin
        input_meta <= ui_in;
        input_sync <= input_meta;
    end

    // One timer covers both the full-demand hold and the depletion intervals.
    reg [5:0] timer;
    reg overdraw;
    // Withdraw support in module order 1, 5, 2, 6, 0, 7, 3, 4.
    reg [7:0] spent;
    wire [7:0] exhausted = {spent[5],spent[3],spent[1],spent[7],
                            spent[6],spent[2],spent[0],spent[4]};

    wire seal = !overdraw && timer==6'd39;
    wire drain = overdraw && timer[2:0]==3'd5;
    wire demand = &input_sync;
    always @(posedge clk) begin
        if (!rst_n || (!overdraw && !demand) || (step && (seal || drain)))
            timer <= 0;
        else if (step)
            timer <= timer + 1'b1;
        if (!rst_n) overdraw <= 1'b0;
        else if (step && demand && seal) overdraw <= 1'b1;
        if (!rst_n) spent <= 0;
        else if (step && drain) spent <= {spent[6:0],1'b1};
    end

    wire [23:0] community;
    soc01_community #(.CHAIN_LAYOUT(CHAIN_LAYOUT)) logic_core (
        .clk(clk), .rst_n(rst_n), .step(step),
        .shift(rotate_tiles),
        .position(x[2:0]), .exhausted(exhausted),
        .touch((touch | {8{overdraw}}) & ~exhausted), .state(community)
    );

    wire [1:0] r, g, b;
    soc01_cube #(.CHAIN_LAYOUT(CHAIN_LAYOUT)) picture (
        .clk(clk), .rst_n(rst_n), .x(x), .y(y), .state(community), .pixel({r,g,b})
    );
    assign uo_out = {hsync, b[0] & visible, g[0] & visible, r[0] & visible,
                     vsync, b[1] & visible, g[1] & visible, r[1] & visible};
endmodule

module soc01_community #(
    parameter CHAIN_LAYOUT = 1'b0
)(
    input  wire clk, rst_n, step, shift,
    input  wire [2:0] position,
    input  wire [7:0] exhausted, touch,
    output reg  [23:0] state
);
    // The countdown is part of the state code. Each tile uses three bits.
    localparam [2:0] DORMANT=0, ALIVE=1, REPRO=2;
    wire [7:0] awake;
    wire [8:0] vacant;
    wire [7:0] opportunity;
    wire [3:0] offer [0:8];
    assign vacant[8] = 1'b0;
    assign offer[8] = 4'b0;

    genvar i;
    generate for (i=0; i<8; i=i+1) begin : neighbours
        localparam integer N = !CHAIN_LAYOUT && i>=4 ? i-4 : 8;
        localparam integer E = i==7 || (!CHAIN_LAYOUT && i==3) ? 8 : i+1;
        localparam integer S = !CHAIN_LAYOUT && i<4 ? i+4 : 8;
        localparam integer W = i==0 || (!CHAIN_LAYOUT && i==4) ? 8 : i-1;
        wire [2:0] here = state[i*3 +: 3];
        wire [3:0] available = {vacant[W],vacant[S],vacant[E],vacant[N]};
        assign awake[i] = !exhausted[i] && !here[2] && (^here[1:0]);
        assign vacant[i] = !exhausted[i] && here==DORMANT;
        wire releasing = here==REPRO && !exhausted[i];
        wire no_ne = !(|available[1:0]);
        assign offer[i][0] = releasing && available[0];
        assign offer[i][1] = releasing && available[1] && !available[0];
        assign offer[i][2] = releasing && available[2] && no_ne;
        assign offer[i][3] = releasing && available[3] && no_ne && !available[2];
        assign opportunity[i] = (here==ALIVE && (|available)) ||
                                 offer[N][2] || offer[E][3] || offer[S][0] || offer[W][1];
    end endgenerate

    // Snapshot the generation, then share one transition circuit across
    // eight clocks in vertical blanking. Each tile sees the old snapshot.
    reg [7:0] old_awake, old_opportunity, old_touch, old_cut;
    wire vertical = !CHAIN_LAYOUT && old_awake[4];
    wire east = old_awake[1] && (CHAIN_LAYOUT ? position!=3'd0 : position[1:0]!=2'd0);
    wire west = old_awake[7] && (CHAIN_LAYOUT ? position!=3'd1 : position[1:0]!=2'd1);
    wire enabled = !old_cut[0];
    wire crowded = vertical && east && west;
    wire pair = (east && west) || (vertical && (east || west));
    wire live = enabled && (old_touch[0] || ((vertical || east || west) && !crowded));
    wire wake = enabled && (old_touch[0] || old_opportunity[0] || pair);
    wire [2:0] current = state[2:0];
    wire offer_seed = current==ALIVE && pair && !crowded && old_opportunity[0];
    wire active = !current[2] && (^current[1:0]);
    wire old_or_dying = current[2] && current[1];
    wire ageing = current[2] || (&current[1:0]);
    wire rescue = old_or_dying ? old_touch[0] : live;
    wire start_hunger = active && !live;
    wire reproduce = live && offer_seed;
    wire stay_alive = (current==DORMANT && wake) || (active && live && !offer_seed) ||
                      (ageing && rescue);
    wire [2:0] aged = current + 1'b1;
    wire [2:0] next_state = (aged & {3{ageing && !rescue}}) |
                            {1'b0,start_hunger || reproduce,start_hunger || stay_alive};

    always @(posedge clk) begin
        if (!rst_n) state <= 0;
        else if (shift) state <= {next_state, state[23:3]};
    end

    always @(posedge clk) begin
        if (step) begin
            old_awake <= awake;
            old_opportunity <= opportunity;
            old_touch <= touch;
            old_cut <= exhausted;
        end else begin
            old_awake <= {old_awake[0],old_awake[7:1]};
            old_opportunity <= {1'b0,old_opportunity[7:1]};
            old_touch <= {1'b0,old_touch[7:1]};
            old_cut <= {1'b0,old_cut[7:1]};
        end
    end
endmodule

module soc01_cube #(
    parameter CHAIN_LAYOUT = 1'b0
)(
    input  wire clk, rst_n,
    input  wire [9:0] x, y,
    input  wire [23:0] state,
    output reg  [5:0] pixel
);
    // Trace one coarse pixel from front to back over nine clock cycles.
    // Coordinates use shifts and adders. No framebuffer or division is needed.
    wire [3:0] phase = x[3:0];
    wire [6:0] line = {1'b0,y[8:3]};
    wire [6:0] width = {1'b0,x[9:4]};
    wire [6:0] u = line + width - 7'd32;
    wire [6:0] v = line - width;
    wire between = phase[0];
    wire u_first = u[1:0] < v[1:0];
    localparam integer COLUMN_BITS = CHAIN_LAYOUT ? 4 : 3;
    reg [COLUMN_BITS-1:0] world_x;
    reg [2:0] world_y;
    wire in_volume = !u[6] && (!u[5] || CHAIN_LAYOUT) && !(|v[6:5]) &&
                  (CHAIN_LAYOUT ? !world_x[COLUMN_BITS-1] && !(|world_y[2:1]) :
                                  !world_x[2] && !world_y[2]);
    wire [2:0] index = CHAIN_LAYOUT ? world_x[2:0] : {world_y[1],world_x[1:0]};
    wire [7:0] high, middle, low;
    genvar cell_bit;
    generate for (cell_bit=0;cell_bit<8;cell_bit=cell_bit+1) begin : coordinates
        assign {high[cell_bit],middle[cell_bit],low[cell_bit]} = state[cell_bit*3 +: 3];
    end endgenerate
    wire [2:0] cell_state = {high[index],middle[index],low[index]};
    wire empty = !(|cell_state) || (&cell_state);
    wire [2:0] deadline;
    assign deadline[2] = !(|cell_state) || (cell_state[2] && (|cell_state[1:0]));
    assign deadline[1] = cell_state==3'd3 || cell_state==3'd4;
    assign deadline[0] = !(cell_state==3'd3 || (cell_state[2] && (^cell_state[1:0])));
    wire [2:0] level = phase[3:1];
    wire floor_mark = phase[3] && phase[1] && u[1] && v[1];
    wire hit = in_volume && ((!empty && level>=deadline) || floor_mark);
    wire [1:0] surface = !between && level==deadline ? 2'd1 :
                        between == u_first ? 2'd2 : 2'd3;
    wire subdued = empty || (cell_state==3'd2 && surface==2'd1) ||
                           (!(|u[1:0]) && !(|v[1:0]));
    reg [2:0] closest, shown;
    wire _unused = &{y[9], y[2:0]};

    always @(posedge clk) begin
        if (!rst_n) begin
            closest <= 0;
            shown <= 0;
        end else begin
            if (phase==0) closest <= 3'b0;
            else if (phase>=2 && phase<=10 && closest==0 && hit)
                closest <= {subdued,surface};
            if (phase==15) shown <= closest;
        end
    end

    // Phase 2 reads the cap. Alternate the X and Y boundary crossings.
    always @(posedge clk) begin
        if (phase==1) begin
            world_x <= u[COLUMN_BITS+1:2];
            world_y <= v[4:2];
        end else if (phase>=2 && phase<=9) begin
            if (between != u_first) world_x <= world_x - 1'b1;
            else world_y <= world_y - 1'b1;
        end
    end

    always @* begin
        case (shown)
            3'b001: pixel = 6'b11_11_01;
            3'b010: pixel = 6'b11_01_00;
            3'b011: pixel = 6'b01_01_11;
            3'b101: pixel = 6'b01_01_00;
            3'b110: pixel = 6'b10_01_00;
            3'b111: pixel = 6'b00_00_10;
            default: pixel = 6'b0;
        endcase
    end
endmodule
// The horizontal total is a multiple of 32. A five-bit subcounter
// can wrap naturally, with only the upper counter needing a line reset.
module soc01_vga (
    input wire clk, reset,
    output reg hsync, vsync,
    output wire display_on,
    output wire [9:0] hpos,
    output reg [9:0] vpos
);
    reg [4:0] low_x, high_x;
    wire low_wrap = &low_x;
    wire line_end = low_wrap && high_x == 5'd24;
    assign hpos = {high_x,low_x};
    assign display_on = high_x < 5'd20 && vpos < 10'd480;
    always @(posedge clk) begin
        if (reset) low_x <= 0;
        else low_x <= low_x + 1'b1;
        if (reset || line_end) high_x <= 0;
        else if (low_wrap) high_x <= high_x + 1'b1;

        if (reset) vpos <= 0;
        else if (line_end) vpos <= vpos == 10'd524 ? 10'd0 : vpos + 1'b1;

        hsync <= !((high_x == 5'd20 && low_x[4]) ||
                   high_x == 5'd21 || high_x == 5'd22 ||
                   (high_x == 5'd23 && !low_x[4]));
        vsync <= vpos[9:1] != 9'd245;
    end
endmodule
`default_nettype wire
