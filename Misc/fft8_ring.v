`timescale 1ns/1ps
// 8-point FFT, shift-register (ring) implementation, magnitude output.
//
// Radix-2 decimation-in-frequency FFT using one shared butterfly. The 8 complex
// words live in a ring of flip-flops that rotates by one position EVERY cycle.
// Each flop copies its neighbour, so there are no read or write address muxes.
// The butterfly is wired to fixed ring positions:
//
//     a-tap = P0,   b-tap = P4 (stage 0) | P2 (stage 1) | P1 (stage 2)
//     decimation-in-frequency butterfly:  a' = a + b,   b' = (a - b) * W
//
// Results are written into the slots the two words are about to move into
// (P7 for a', P3 / P1 / P0 for b'). A stage takes 8 rotations; only 4 of them
// line up a valid pair, the other 4 just rotate. After 8 rotations the ring is
// back in its original alignment, so the next stage starts aligned.
//
// Output = magnitude of bins 0..4 (bins 5..7 are conjugate mirrors for real
// input):   |X| ~= max(|real|,|imaginary|) + (3/8) * min(|real|,|imaginary|)
//
// Interface (digital pins: 9 in + 13 out, clk/rst supplied separately):
//   in : data_in[DATA_WIDTH-1:0] (signed), input_valid
//   out: data_out[DATA_WIDTH+GROWTH_BITS-1:0] (UNSIGNED magnitude), output_valid, busy
//
// Protocol:
//   LOAD   : input_valid=1 in the idle state marks the first sample. The 8 real
//            samples x[0]..x[7] must be on data_in in 8 CONSECUTIVE cycles with
//            input_valid held high. If input_valid drops before the 8th sample
//            the frame is ABORTED: the core returns to idle (busy goes low, no
//            output) and a new frame may start.
//   COMPUTE: 24 cycles. data_in and input_valid are ignored.
//   UNLOAD : 18 cycles. output_valid pulses at the unload cycles named
//            OUTPUT_PULSE_BIN_0..4 (0, 4, 10, 14, 17) carrying |X0|..|X4|.
//            data_out is forced to zero whenever output_valid is low.
//   busy   : high from the cycle after the first sample until the last pulse.
//   Total  : 8 + 24 + 18 = 50 cycles per frame.
module fft8_ring #(
    parameter DATA_WIDTH            = 8,
    parameter GROWTH_BITS           = 3,    // log2(8 points): fixed by the transform, do not override
    parameter TWIDDLE_FRACTION_BITS = 6,    // fractional bits of the twiddle constant
    parameter TWIDDLE_CONSTANT      = 45    // round(cos(pi/4) * 2^TWIDDLE_FRACTION_BITS)
) (
    input  wire                                clk,
    input  wire                                rst_n,
    input  wire                                input_valid,
    input  wire signed [DATA_WIDTH-1:0]        data_in,
    output wire                                busy,
    output wire                                output_valid,
    output wire        [DATA_WIDTH+GROWTH_BITS-1:0] data_out
);
    localparam INTERNAL_WIDTH = DATA_WIDTH + GROWTH_BITS;
    localparam signed [INTERNAL_WIDTH-1:0] TWIDDLE_CONSTANT_SIGNED = TWIDDLE_CONSTANT;

    // ------------------------------------------------------------------
    // Control states
    // ------------------------------------------------------------------
    localparam [1:0] STATE_IDLE    = 2'd0;
    localparam [1:0] STATE_LOAD    = 2'd1;
    localparam [1:0] STATE_COMPUTE = 2'd2;
    localparam [1:0] STATE_UNLOAD  = 2'd3;

    // ------------------------------------------------------------------
    // Schedule: one counter serves every phase
    //   LOAD   : LOAD_START_COUNT .. LOAD_LAST_COUNT  (sample index)
    //   COMPUTE: 0 .. COMPUTE_LAST_COUNT  (stage = upper bits, rotation step = lower bits)
    //   UNLOAD : 0 .. UNLOAD_LAST_COUNT
    // ------------------------------------------------------------------
    localparam COUNTER_WIDTH = 5;
    localparam STEP_BITS     = 3;                       // 8 rotation steps per stage
    localparam STAGE_BITS    = COUNTER_WIDTH - STEP_BITS;

    localparam [COUNTER_WIDTH-1:0] COUNTER_ZERO        = 0;
    localparam [COUNTER_WIDTH-1:0] LOAD_START_COUNT    = 1;    // counter value after the first sample
    localparam [COUNTER_WIDTH-1:0] LOAD_LAST_COUNT     = 7;    // 8th sample is on data_in
    localparam [COUNTER_WIDTH-1:0] COMPUTE_LAST_COUNT  = 23;   // 3 stages x 8 steps - 1

    // Unload cycles at which output_valid pulses (P0 holds ring position count mod 8;
    // the bit-reversed output order puts X0, X1, X2, X3, X4 at positions 0, 4, 2, 6, 1)
    localparam [COUNTER_WIDTH-1:0] OUTPUT_PULSE_BIN_0  = 0;
    localparam [COUNTER_WIDTH-1:0] OUTPUT_PULSE_BIN_1  = 4;
    localparam [COUNTER_WIDTH-1:0] OUTPUT_PULSE_BIN_2  = 10;
    localparam [COUNTER_WIDTH-1:0] OUTPUT_PULSE_BIN_3  = 14;
    localparam [COUNTER_WIDTH-1:0] OUTPUT_PULSE_BIN_4  = 17;
    localparam [COUNTER_WIDTH-1:0] UNLOAD_LAST_COUNT   = OUTPUT_PULSE_BIN_4;

    // Stages of the decimation-in-frequency transform, named by pair distance
    localparam [STAGE_BITS-1:0] STAGE_0 = 0;   // pairs 4 apart
    localparam [STAGE_BITS-1:0] STAGE_1 = 1;   // pairs 2 apart
    localparam [STAGE_BITS-1:0] STAGE_2 = 2;   // pairs 1 apart
    localparam PAIR_DISTANCE_STAGE_0 = 4;
    localparam PAIR_DISTANCE_STAGE_1 = 2;
    localparam PAIR_DISTANCE_STAGE_2 = 1;

    // Twiddle factors W8^k used by the butterfly
    localparam [1:0] TWIDDLE_ONE     = 2'd0;   // 1
    localparam [1:0] TWIDDLE_W8_1    = 2'd1;   // (1 - j)/sqrt(2)
    localparam [1:0] TWIDDLE_MINUS_J = 2'd2;   // -j
    localparam [1:0] TWIDDLE_W8_3    = 2'd3;   // (-1 - j)/sqrt(2)

    reg [1:0]               state;
    reg [COUNTER_WIDTH-1:0] phase_counter;

    wire [STAGE_BITS-1:0] stage         = phase_counter[COUNTER_WIDTH-1:STEP_BITS];
    wire [STEP_BITS-1:0]  rotation_step = phase_counter[STEP_BITS-1:0];

    assign busy = (state != STATE_IDLE);

    // ------------------------------------------------------------------
    // The ring: one vector of NUM_WORDS words. Position k occupies bits
    // [k*WORD_WIDTH +: WORD_WIDTH]. Each word is {real, imaginary}:
    //   real      = word[WORD_WIDTH-1:INTERNAL_WIDTH]   (bits 21..11)
    //   imaginary = word[INTERNAL_WIDTH-1:0]            (bits 10..0)
    // ------------------------------------------------------------------
    localparam NUM_WORDS  = 8;
    localparam WORD_WIDTH = 2 * INTERNAL_WIDTH;
    localparam RING_WIDTH = NUM_WORDS * WORD_WIDTH;

    localparam A_POSITION = 0;                                      // the a word is always at P0
    // The b word sits PAIR_DISTANCE positions from a; its result b' is written one
    // position lower, which is the slot the b word is about to rotate into.
    localparam B_RESULT_POSITION_STAGE_0 = PAIR_DISTANCE_STAGE_0 - 1;   // 3
    localparam B_RESULT_POSITION_STAGE_1 = PAIR_DISTANCE_STAGE_1 - 1;   // 1
    localparam B_RESULT_POSITION_STAGE_2 = PAIR_DISTANCE_STAGE_2 - 1;   // 0

    reg [RING_WIDTH-1:0] ring_current;   // the flip-flops
    reg [RING_WIDTH-1:0] ring_next;      // logic feeding them (not storage)

    wire [WORD_WIDTH-1:0] a_word = ring_current[A_POSITION*WORD_WIDTH +: WORD_WIDTH];
    wire signed [INTERNAL_WIDTH-1:0] a_real      = a_word[INTERNAL_WIDTH +: INTERNAL_WIDTH];
    wire signed [INTERNAL_WIDTH-1:0] a_imaginary = a_word[0 +: INTERNAL_WIDTH];

    reg [WORD_WIDTH-1:0] b_word;
    always @(*) begin
        case (stage)
            STAGE_0: b_word = ring_current[(A_POSITION + PAIR_DISTANCE_STAGE_0)*WORD_WIDTH +: WORD_WIDTH];
            STAGE_1: b_word = ring_current[(A_POSITION + PAIR_DISTANCE_STAGE_1)*WORD_WIDTH +: WORD_WIDTH];
            default: b_word = ring_current[(A_POSITION + PAIR_DISTANCE_STAGE_2)*WORD_WIDTH +: WORD_WIDTH];
        endcase
    end
    wire signed [INTERNAL_WIDTH-1:0] b_real      = b_word[INTERNAL_WIDTH +: INTERNAL_WIDTH];
    wire signed [INTERNAL_WIDTH-1:0] b_imaginary = b_word[0 +: INTERNAL_WIDTH];

    // ------------------------------------------------------------------
    // Which rotation steps hold a valid pair, and which twiddle applies.
    // A step is valid when the a word's index has a 0 in the pair-distance bit,
    // i.e. (rotation_step & PAIR_DISTANCE) == 0.
    //   stage 0: pairs (i, i+4)   valid steps 0..3        W8^step
    //   stage 1: pairs (i, i+2)   valid steps 0,1,4,5     1 or -j
    //   stage 2: pairs (i, i+1)   valid steps 0,2,4,6     1
    // ------------------------------------------------------------------
    reg       butterfly_valid;
    reg [1:0] twiddle_select;
    always @(*) begin
        butterfly_valid = 1'b0;
        twiddle_select  = TWIDDLE_ONE;
        if (state == STATE_COMPUTE) begin
            case (stage)
                STAGE_0: begin
                    butterfly_valid = ((rotation_step & PAIR_DISTANCE_STAGE_0) == 0);
                    twiddle_select  = rotation_step[1:0];            // W8^step, step 0..3
                end
                STAGE_1: begin
                    butterfly_valid = ((rotation_step & PAIR_DISTANCE_STAGE_1) == 0);
                    twiddle_select  = {rotation_step[0], 1'b0};      // step 0,1 -> 1 or -j
                end
                default: begin
                    butterfly_valid = ((rotation_step & PAIR_DISTANCE_STAGE_2) == 0);
                    twiddle_select  = TWIDDLE_ONE;
                end
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Decimation-in-frequency butterfly: a' = a + b, b' = (a - b) * W
    // ------------------------------------------------------------------
    wire signed [INTERNAL_WIDTH-1:0] sum_re = a_real + b_real;
    wire signed [INTERNAL_WIDTH-1:0] sum_im = a_imaginary + b_imaginary;
    wire signed [INTERNAL_WIDTH-1:0] diff_re = a_real - b_real;
    wire signed [INTERNAL_WIDTH-1:0] diff_im = a_imaginary - b_imaginary;

    wire signed [INTERNAL_WIDTH:0] diff_re_plus_im = diff_re + diff_im;
    wire signed [INTERNAL_WIDTH:0] diff_im_minus_re = diff_im - diff_re;
    wire signed [2*INTERNAL_WIDTH:0] sum_tw = diff_re_plus_im * TWIDDLE_CONSTANT_SIGNED;
    wire signed [2*INTERNAL_WIDTH:0] diff_tw = diff_im_minus_re * TWIDDLE_CONSTANT_SIGNED;
    wire signed [2*INTERNAL_WIDTH:0] neg_sum_tw = -sum_tw;
    wire signed [2*INTERNAL_WIDTH:0] sum_tw_sh = sum_tw >>> TWIDDLE_FRACTION_BITS;
    wire signed [2*INTERNAL_WIDTH:0] diff_tw_sh = diff_tw >>> TWIDDLE_FRACTION_BITS;
    wire signed [2*INTERNAL_WIDTH:0] neg_sum_tw_sh = neg_sum_tw >>> TWIDDLE_FRACTION_BITS;

    reg signed [INTERNAL_WIDTH-1:0] twiddled_real;
    reg signed [INTERNAL_WIDTH-1:0] twiddled_imaginary;
    always @(*) begin
        case (twiddle_select)
            TWIDDLE_ONE: begin
                twiddled_real = diff_re;
                twiddled_imaginary = diff_im;
            end
            TWIDDLE_W8_1: begin
                twiddled_real = sum_tw_sh[INTERNAL_WIDTH-1:0];
                twiddled_imaginary = diff_tw_sh[INTERNAL_WIDTH-1:0];
            end
            TWIDDLE_MINUS_J: begin
                twiddled_real = diff_im;
                twiddled_imaginary = -diff_re;
            end
            default: begin  // TWIDDLE_W8_3
                twiddled_real = diff_tw_sh[INTERNAL_WIDTH-1:0];
                twiddled_imaginary = neg_sum_tw_sh[INTERNAL_WIDTH-1:0];
            end
        endcase
    end

    // ------------------------------------------------------------------
    // Ring next-state: every position copies its neighbour (P[k] <= P[k+1])
    // except where a butterfly result or the input sample is inserted.
    // ------------------------------------------------------------------
    wire load_phase = (state == STATE_IDLE) || (state == STATE_LOAD);

    wire [WORD_WIDTH-1:0] sum_word      = {sum_re, sum_im};
    wire [WORD_WIDTH-1:0] twiddled_word = {twiddled_real, twiddled_imaginary};
    // New input sample: sign-extended real part, imaginary part zero
    wire [WORD_WIDTH-1:0] loaded_word   = {{(INTERNAL_WIDTH-DATA_WIDTH){data_in[DATA_WIDTH-1]}}, data_in,
                                           {INTERNAL_WIDTH{1'b0}}};

    // The word that enters the ring at the last position
    wire [WORD_WIDTH-1:0] new_word = load_phase ? loaded_word
                                                : (butterfly_valid ? sum_word : a_word);

    always @(*) begin
        // Default: every position copies its neighbour (P[k] <= P[k+1])
        ring_next = {new_word, ring_current[RING_WIDTH-1 : WORD_WIDTH]};

        // The b' result goes into the slot the b word is about to move into
        if (butterfly_valid) begin
            case (stage)
                STAGE_0: ring_next[B_RESULT_POSITION_STAGE_0*WORD_WIDTH +: WORD_WIDTH] = twiddled_word;
                STAGE_1: ring_next[B_RESULT_POSITION_STAGE_1*WORD_WIDTH +: WORD_WIDTH] = twiddled_word;
                STAGE_2: ring_next[B_RESULT_POSITION_STAGE_2*WORD_WIDTH +: WORD_WIDTH] = twiddled_word;
                default: ;
            endcase
        end
    end

    // No reset and no enable: the ring rotates every cycle and only its
    // contents after a full load are ever used.
    always @(posedge clk) begin
        ring_current <= ring_next;
    end

    // ------------------------------------------------------------------
    // Magnitude of the word currently at P0: larger component + 3/8 * smaller component
    // After compute, ring position p holds X[bit_reverse_3(p)], so in unload cycle u
    // P0 holds position (u mod 8); the pulse cycles are listed in OUTPUT_PULSE_BIN_*.
    // |-2^(INTERNAL_WIDTH-1)| = 2^(INTERNAL_WIDTH-1) fits in INTERNAL_WIDTH bits when read as unsigned.
    // ------------------------------------------------------------------
    localparam QUARTER_SHIFT = 2;   // 3/8 = 1/4 + 1/8
    localparam EIGHTH_SHIFT  = 3;

    wire [INTERNAL_WIDTH-1:0] absolute_real      = a_real[INTERNAL_WIDTH-1]      ? (~$unsigned(a_real) + 1'b1)      : $unsigned(a_real);
    wire [INTERNAL_WIDTH-1:0] absolute_imaginary = a_imaginary[INTERNAL_WIDTH-1] ? (~$unsigned(a_imaginary) + 1'b1) : $unsigned(a_imaginary);
    reg [INTERNAL_WIDTH:0] larger_component;
    reg [INTERNAL_WIDTH:0] smaller_component;
    always @(*) begin
        if (absolute_real >= absolute_imaginary) begin
            larger_component  = {1'b0, absolute_real};
            smaller_component = {1'b0, absolute_imaginary};
        end else begin
            larger_component  = {1'b0, absolute_imaginary};
            smaller_component = {1'b0, absolute_real};
        end
    end
    wire [INTERNAL_WIDTH:0] magnitude_wide = larger_component + (smaller_component >> QUARTER_SHIFT) + (smaller_component >> EIGHTH_SHIFT);

    assign output_valid = (state == STATE_UNLOAD) &&
                          (phase_counter == OUTPUT_PULSE_BIN_0 || phase_counter == OUTPUT_PULSE_BIN_1 ||
                           phase_counter == OUTPUT_PULSE_BIN_2 || phase_counter == OUTPUT_PULSE_BIN_3 ||
                           phase_counter == OUTPUT_PULSE_BIN_4);

    // data_out is zero unless output_valid is high
    assign data_out = output_valid ? magnitude_wide[INTERNAL_WIDTH-1:0] : {INTERNAL_WIDTH{1'b0}};

    // ------------------------------------------------------------------
    // Control FSM
    // ------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= STATE_IDLE;
            phase_counter <= COUNTER_ZERO;
        end else begin
            case (state)
                STATE_IDLE: begin
                    if (input_valid) begin  // first sample is on data_in now
                        state <= STATE_LOAD;
                        phase_counter <= LOAD_START_COUNT;
                    end
                end
                STATE_LOAD: begin
                    if (!input_valid) begin  // sample missing: abort the frame
                        state <= STATE_IDLE;
                        phase_counter <= COUNTER_ZERO;
                    end else if (phase_counter == LOAD_LAST_COUNT) begin  // last sample is on data_in now
                        state <= STATE_COMPUTE;
                        phase_counter <= COUNTER_ZERO;
                    end else begin
                        phase_counter <= phase_counter + 1'b1;
                    end
                end
                STATE_COMPUTE: begin
                    if (phase_counter == COMPUTE_LAST_COUNT) begin
                        state <= STATE_UNLOAD;
                        phase_counter <= COUNTER_ZERO;
                    end else begin
                        phase_counter <= phase_counter + 1'b1;
                    end
                end
                STATE_UNLOAD: begin
                    if (phase_counter == UNLOAD_LAST_COUNT) begin
                        state <= STATE_IDLE;
                        phase_counter <= COUNTER_ZERO;
                    end else begin
                        phase_counter <= phase_counter + 1'b1;
                    end
                end
            endcase
        end
    end
endmodule
