`timescale 1ns/1ps
module fft8_ring_tb;
    // ------------------------------------------------------------------
    // Design configuration (must match the DUT)
    // ------------------------------------------------------------------
    localparam DATA_WIDTH            = 8;
    localparam GROWTH_BITS           = 3;
    localparam FRACTION_BITS         = 3;      // fractional bits of the input data
    localparam TWIDDLE_FRACTION_BITS = 6;
    localparam INTERNAL_WIDTH        = DATA_WIDTH + GROWTH_BITS;
    localparam real FIXED_POINT_SCALE = 8.0;   // 2^FRACTION_BITS
    localparam NUM_SAMPLES           = 8;
    localparam NUM_BINS              = 5;      // |X0| .. |X4| are returned

    // ------------------------------------------------------------------
    // Timing
    // ------------------------------------------------------------------
    localparam CLOCK_HALF_PERIOD_NS      = 50;   // 10 MHz
    localparam RESET_CYCLES              = 3;
    localparam OUTPUT_WAIT_LIMIT_CYCLES  = 200;  // give up waiting for output_valid
    localparam IDLE_CHECK_CYCLES         = 3;    // idle cycles checked after the last pulse
    localparam JUNK_CYCLES_DURING_COMPUTE = 20;  // must stay below the 24-cycle compute phase
    localparam ABORT_OBSERVE_CYCLES      = 80;   // longer than a whole 50-cycle frame

    // output_valid pulse offsets from the first pulse, per bin
    localparam PULSE_OFFSET_BIN_0 = 0;
    localparam PULSE_OFFSET_BIN_1 = 4;
    localparam PULSE_OFFSET_BIN_2 = 10;
    localparam PULSE_OFFSET_BIN_3 = 14;
    localparam PULSE_OFFSET_BIN_4 = 17;

    // ------------------------------------------------------------------
    // Tolerances for |X| checks. The design approximates |X| by
    //   larger + 3/8 * smaller      (error +6.8% / -2.8%)
    // and the fixed-point arithmetic adds a little more (see below).
    // One output LSB is 1/FIXED_POINT_SCALE = 0.125.
    // ------------------------------------------------------------------
    localparam real MAGNITUDE_TOLERANCE_BELOW = 0.035;  // 2.8% method + 0.56% twiddle constant, rounded up
    localparam real MAGNITUDE_TOLERANCE_ABOVE = 0.075;  // 6.8% method, rounded up
    localparam real ABSOLUTE_TOLERANCE        = 0.6;    // floor shifts + rotation rounding, about 5 LSB
                                                        // (worst case seen in 250k random frames: 0.49)
    localparam real EXACT_TOLERANCE           = 0.0001; // cases where the result must be exact

    // ------------------------------------------------------------------
    // Test data
    // ------------------------------------------------------------------
    localparam GARBAGE_SAMPLE_VALUE  = 77;    // on data_in while input_valid is low
    localparam JUNK_SAMPLE_VALUE     = 100;   // on data_in while the core must ignore it
    localparam MAX_RAW_SAMPLE        = 127;   // largest raw 8-bit sample
    localparam MIN_RAW_SAMPLE        = -128;  // smallest raw 8-bit sample

    localparam RANDOM_FRAMES_PER_MODE = 100;
    localparam RANDOM_SEED            = 12345;
    localparam RANDOM_MODE_UNIFORM    = 0;    // any raw 8-bit value
    localparam RANDOM_MODE_EXTREMES   = 1;    // only -128 or +127
    localparam RANDOM_MODE_SMALL      = 2;    // raw values -8 .. +7
    localparam SMALL_AMPLITUDE_MASK   = 15;
    localparam SMALL_AMPLITUDE_OFFSET = 8;

    localparam real PI = 3.14159265358979323846;

    // ------------------------------------------------------------------
    // Signals
    // ------------------------------------------------------------------
    reg clock;
    reg reset_n;
    reg input_valid;
    reg signed [DATA_WIDTH-1:0] data_in;
    wire busy;
    wire output_valid;
    wire [INTERNAL_WIDTH-1:0] data_out;

    reg signed [DATA_WIDTH-1:0] frame_samples [0:NUM_SAMPLES-1];   // raw samples of the next frame
    reg [INTERNAL_WIDTH-1:0] captured_magnitudes [0:NUM_BINS-1];   // captured magnitudes of bins 0..4

    integer pass_count;
    integer fail_count;
    integer random_seed;
    reg verbose_checks;   // print PASS lines (off during random testing)

    fft8_ring #(
        .DATA_WIDTH(DATA_WIDTH),
        .GROWTH_BITS(GROWTH_BITS),
        .TWIDDLE_FRACTION_BITS(TWIDDLE_FRACTION_BITS)
    ) device_under_test (
        .clk(clock),
        .rst_n(reset_n),
        .input_valid(input_valid),
        .data_in(data_in),
        .busy(busy),
        .output_valid(output_valid),
        .data_out(data_out)
    );

    always #(CLOCK_HALF_PERIOD_NS) clock = ~clock;

    // Whole number -> fixed point (explicit truncation to DATA_WIDTH bits)
    function automatic signed [DATA_WIDTH-1:0] to_fixed_point;
        input integer value;
        reg signed [31:0] shifted;
        begin
            shifted        = value << FRACTION_BITS;
            to_fixed_point = shifted[DATA_WIDTH-1:0];
        end
    endfunction

    // output_valid pulse offset (cycles after the first pulse) expected for each bin
    function integer expected_offset;
        input integer bin_index;
        begin
            case (bin_index)
                0:       expected_offset = PULSE_OFFSET_BIN_0;
                1:       expected_offset = PULSE_OFFSET_BIN_1;
                2:       expected_offset = PULSE_OFFSET_BIN_2;
                3:       expected_offset = PULSE_OFFSET_BIN_3;
                default: expected_offset = PULSE_OFFSET_BIN_4;
            endcase
        end
    endfunction

    // Send frame_samples[0..7] on 8 consecutive cycles (input_valid high throughout).
    // junk_cycles : cycles of input_valid=1 garbage sent afterwards while the core computes
    task send_frame;
        input integer junk_cycles;
        integer sample_index;
        integer junk_index;
        begin
            for (sample_index = 0; sample_index < NUM_SAMPLES; sample_index = sample_index + 1) begin
                @(negedge clock);
                data_in     = frame_samples[sample_index];
                input_valid = 1'b1;
            end
            for (junk_index = 0; junk_index < junk_cycles; junk_index = junk_index + 1) begin
                @(negedge clock);
                input_valid = 1'b1;
                data_in     = JUNK_SAMPLE_VALUE;
            end
            @(negedge clock);
            input_valid = 1'b0;
            data_in     = 0;
        end
    endtask

    // Send a frame of whole-number samples (converted to fixed point)
    task apply_real_input;
        input integer junk_cycles;
        input integer sample_0;
        input integer sample_1;
        input integer sample_2;
        input integer sample_3;
        input integer sample_4;
        input integer sample_5;
        input integer sample_6;
        input integer sample_7;
        begin
            frame_samples[0] = to_fixed_point(sample_0);
            frame_samples[1] = to_fixed_point(sample_1);
            frame_samples[2] = to_fixed_point(sample_2);
            frame_samples[3] = to_fixed_point(sample_3);
            frame_samples[4] = to_fixed_point(sample_4);
            frame_samples[5] = to_fixed_point(sample_5);
            frame_samples[6] = to_fixed_point(sample_6);
            frame_samples[7] = to_fixed_point(sample_7);
            send_frame(junk_cycles);
        end
    endtask

    // Collect the five output_valid pulses, checking their timing, that data_out is
    // zero whenever output_valid is low, and that the core returns to idle afterwards.
    task capture_output;
        integer bin_index;
        integer cycles_waited;
        integer first_pulse_cycle;
        integer idle_check_index;
        begin
            cycles_waited     = 0;
            bin_index         = 0;
            first_pulse_cycle = 0;
            @(posedge clock); #1;
            if (busy !== 1'b1) begin
                $display("FAIL busy not asserted during compute");
                fail_count = fail_count + 1;
            end
            while ((bin_index < NUM_BINS) && (cycles_waited < OUTPUT_WAIT_LIMIT_CYCLES)) begin
                if (output_valid === 1'b1) begin
                    if (bin_index == 0) first_pulse_cycle = cycles_waited;
                    captured_magnitudes[bin_index] = data_out;
                    if ((cycles_waited - first_pulse_cycle) != expected_offset(bin_index)) begin
                        $display("FAIL pulse %0d at offset %0d, expected %0d", bin_index, cycles_waited - first_pulse_cycle, expected_offset(bin_index));
                        fail_count = fail_count + 1;
                    end
                    bin_index = bin_index + 1;
                end else if (data_out !== {INTERNAL_WIDTH{1'b0}}) begin
                    $display("FAIL data_out not zero while output_valid is low (cycle %0d)", cycles_waited);
                    fail_count = fail_count + 1;
                end
                @(posedge clock); #1;
                cycles_waited = cycles_waited + 1;
            end
            if (bin_index < NUM_BINS) begin
                $display("FAIL timeout: only %0d output_valid pulses seen", bin_index);
                fail_count = fail_count + 1;
            end else begin
                for (idle_check_index = 0; idle_check_index < IDLE_CHECK_CYCLES; idle_check_index = idle_check_index + 1) begin
                    if ((output_valid !== 1'b0) || (busy !== 1'b0)) begin
                        $display("FAIL core did not return to idle (extra pulse or busy stuck)");
                        fail_count = fail_count + 1;
                    end
                    if (data_out !== {INTERNAL_WIDTH{1'b0}}) begin
                        $display("FAIL data_out not zero while idle");
                        fail_count = fail_count + 1;
                    end
                    @(posedge clock); #1;
                end
            end
        end
    endtask

    // The expected value is the exact |X| of the ideal complex bin (expected_real + j*expected_imaginary).
    // The result must lie in
    //   [exact*(1 - relative_tolerance_below) - absolute_tolerance,
    //    exact*(1 + relative_tolerance_above) + absolute_tolerance]
    task check_magnitude;
        input integer index;
        input real expected_real;
        input real expected_imaginary;
        input real relative_tolerance_below;
        input real relative_tolerance_above;
        input real absolute_tolerance;
        real exact;
        real actual;
        real lower_limit;
        real upper_limit;
        begin
            exact       = $sqrt(expected_real * expected_real + expected_imaginary * expected_imaginary);
            actual      = $itor(captured_magnitudes[index]) / FIXED_POINT_SCALE;
            lower_limit = exact * (1.0 - relative_tolerance_below) - absolute_tolerance;
            upper_limit = exact * (1.0 + relative_tolerance_above) + absolute_tolerance;
            if ((actual >= lower_limit) && (actual <= upper_limit)) begin
                pass_count = pass_count + 1;
                if (verbose_checks)
                    $display("PASS |X[%0d]| exact %0.6f   got %0.6f", index, exact, actual);
            end else begin
                fail_count = fail_count + 1;
                $display("FAIL |X[%0d]| exact %0.6f   got %0.6f   allowed [%0.6f, %0.6f]", index, exact, actual, lower_limit, upper_limit);
            end
        end
    endtask

    // Check against the approximation tolerances
    task check_approximate;
        input integer index;
        input real expected_real;
        input real expected_imaginary;
        begin
            check_magnitude(index, expected_real, expected_imaginary,
                            MAGNITUDE_TOLERANCE_BELOW, MAGNITUDE_TOLERANCE_ABOVE, ABSOLUTE_TOLERANCE);
        end
    endtask

    // Check for results that must be exact (one component is zero or the result is zero)
    task check_exact;
        input integer index;
        input real expected_real;
        input real expected_imaginary;
        begin
            check_magnitude(index, expected_real, expected_imaginary, 0.0, 0.0, EXACT_TOLERANCE);
        end
    endtask

    task print_magnitudes;
        integer bin_index;
        begin
            for (bin_index = 0; bin_index < NUM_BINS; bin_index = bin_index + 1)
                $display("|X[%0d]| = %0.6f", bin_index, $itor(captured_magnitudes[bin_index]) / FIXED_POINT_SCALE);
        end
    endtask

    // Start a frame, drop input_valid after samples_before_drop samples, and check that
    // the core aborts: busy goes low at once and no output appears afterwards.
    task run_abort_test;
        input integer samples_before_drop;
        integer sample_index;
        integer cycle_index;
        begin
            for (sample_index = 0; sample_index < samples_before_drop; sample_index = sample_index + 1) begin
                @(negedge clock);
                data_in     = to_fixed_point(sample_index + 1);
                input_valid = 1'b1;
            end
            @(negedge clock);
            input_valid = 1'b0;
            data_in     = GARBAGE_SAMPLE_VALUE;
            @(posedge clock); #1;
            if (busy !== 1'b0) begin
                $display("FAIL core did not abort after input_valid dropped (after %0d samples)", samples_before_drop);
                fail_count = fail_count + 1;
            end else begin
                pass_count = pass_count + 1;
                if (verbose_checks) $display("PASS abort after %0d samples: busy low", samples_before_drop);
            end
            for (cycle_index = 0; cycle_index < ABORT_OBSERVE_CYCLES; cycle_index = cycle_index + 1) begin
                if ((output_valid !== 1'b0) || (data_out !== {INTERNAL_WIDTH{1'b0}})) begin
                    $display("FAIL output activity after an aborted frame (after %0d samples)", samples_before_drop);
                    fail_count = fail_count + 1;
                end
                @(posedge clock); #1;
            end
        end
    endtask

    // Random frames checked against the exact DFT computed with $cos and $sin
    task run_random_frames;
        input integer mode;
        integer frame_index;
        integer sample_index;
        integer bin_index;
        integer failures_before;
        integer random_value;
        integer small_value;
        real real_sum;
        real imaginary_sum;
        real angle;
        real sample_value;
        begin
            failures_before = fail_count;
            verbose_checks  = 1'b0;
            for (frame_index = 0; frame_index < RANDOM_FRAMES_PER_MODE; frame_index = frame_index + 1) begin
                for (sample_index = 0; sample_index < NUM_SAMPLES; sample_index = sample_index + 1) begin
                    random_value = $random(random_seed);
                    case (mode)
                        RANDOM_MODE_UNIFORM:
                            frame_samples[sample_index] = random_value[DATA_WIDTH-1:0];
                        RANDOM_MODE_EXTREMES:
                            if (random_value[0]) frame_samples[sample_index] = MAX_RAW_SAMPLE;
                            else                 frame_samples[sample_index] = MIN_RAW_SAMPLE;
                        default: begin
                            small_value = (random_value & SMALL_AMPLITUDE_MASK) - SMALL_AMPLITUDE_OFFSET;
                            frame_samples[sample_index] = small_value[DATA_WIDTH-1:0];
                        end
                    endcase
                end
                send_frame(0);
                capture_output;
                for (bin_index = 0; bin_index < NUM_BINS; bin_index = bin_index + 1) begin
                    real_sum      = 0.0;
                    imaginary_sum = 0.0;
                    for (sample_index = 0; sample_index < NUM_SAMPLES; sample_index = sample_index + 1) begin
                        sample_value  = $itor(frame_samples[sample_index]) / FIXED_POINT_SCALE;
                        angle         = 2.0 * PI * bin_index * sample_index / NUM_SAMPLES;
                        real_sum      = real_sum + sample_value * $cos(angle);
                        imaginary_sum = imaginary_sum - sample_value * $sin(angle);
                    end
                    check_approximate(bin_index, real_sum, imaginary_sum);
                end
            end
            verbose_checks = 1'b1;
            $display("random mode %0d: %0d frames, %0d failing checks", mode, RANDOM_FRAMES_PER_MODE, fail_count - failures_before);
        end
    endtask

    integer loop_index;

    initial begin
        clock          = 1'b0;
        reset_n        = 1'b0;
        input_valid    = 1'b0;
        data_in        = 0;
        pass_count     = 0;
        fail_count     = 0;
        random_seed    = RANDOM_SEED;
        verbose_checks = 1'b1;
        for (loop_index = 0; loop_index < NUM_BINS; loop_index = loop_index + 1)
            captured_magnitudes[loop_index] = 0;
        for (loop_index = 0; loop_index < NUM_SAMPLES; loop_index = loop_index + 1)
            frame_samples[loop_index] = 0;
        repeat (RESET_CYCLES) @(posedge clock);
        @(negedge clock);
        reset_n = 1'b1;
        @(posedge clock);

        $display("");
        $display("==============================");
        $display("TEST 1: IMPULSE");
        $display("==============================");
        apply_real_input(0, 1, 0, 0, 0, 0, 0, 0, 0);
        capture_output;
        for (loop_index = 0; loop_index < NUM_BINS; loop_index = loop_index + 1)
            check_exact(loop_index, 1.0, 0.0);

        $display("");
        $display("==============================");
        $display("TEST 2: DC SIGNAL");
        $display("==============================");
        apply_real_input(0, 1, 1, 1, 1, 1, 1, 1, 1);
        capture_output;
        check_exact(0, 8.0, 0.0);
        for (loop_index = 1; loop_index < NUM_BINS; loop_index = loop_index + 1)
            check_exact(loop_index, 0.0, 0.0);

        $display("");
        $display("==============================");
        $display("TEST 3: ALTERNATING");
        $display("==============================");
        apply_real_input(0, 1, -1, 1, -1, 1, -1, 1, -1);
        capture_output;
        for (loop_index = 0; loop_index < NUM_BINS; loop_index = loop_index + 1)
            if (loop_index == 4) check_exact(loop_index, 8.0, 0.0);
            else                 check_exact(loop_index, 0.0, 0.0);

        $display("");
        $display("==============================");
        $display("TEST 4: GENERAL INPUT");
        $display("==============================");
        apply_real_input(0, 1, 2, 3, 4, 0, 0, 0, 0);
        capture_output;
        check_approximate(0, 10.0, 0.0);
        check_approximate(1, -0.41421356, -7.24264069);
        check_approximate(2, -2.0, 2.0);
        check_approximate(3, 2.41421356, -1.24264069);
        check_approximate(4, -2.0, 0.0);
        $display("");
        $display("------------------------------");
        $display("FULL TEST 4 MAGNITUDES");
        $display("------------------------------");
        print_magnitudes;

        $display("");
        $display("==============================");
        $display("TEST 5: RAMP INPUT");
        $display("==============================");
        apply_real_input(0, 1, 2, 3, 4, 5, 6, 7, 8);
        capture_output;
        check_approximate(0, 36.0, 0.0);
        check_approximate(1, -4.0, 9.65685425);
        check_approximate(2, -4.0, 4.0);
        check_approximate(3, -4.0, 1.65685425);
        check_approximate(4, -4.0, 0.0);
        print_magnitudes;

        $display("");
        $display("==============================");
        $display("TEST 6: MIXED INPUT");
        $display("==============================");
        apply_real_input(0, 3, -1, 4, 1, 5, -9, 2, 6);
        capture_output;
        check_approximate(0, 11.0, 0.0);
        check_approximate(1, 7.192388, -4.121320);
        check_approximate(2, 2.0, 17.0);
        check_approximate(3, -11.192388, -0.121320);
        check_approximate(4, 17.0, 0.0);
        print_magnitudes;

        $display("");
        $display("==============================");
        $display("TEST 7: ASYMMETRIC INPUT");
        $display("==============================");
        apply_real_input(0, 2, 0, 1, -3, 4, 2, -1, 5);
        capture_output;
        check_approximate(0, 10.0, 0.0);
        check_approximate(1, 2.242641, 5.071068);
        check_approximate(2, 6.0, 0.0);
        check_approximate(3, -6.242641, 9.071068);
        check_approximate(4, 2.0, 0.0);
        print_magnitudes;

        $display("");
        $display("==============================");
        $display("TEST 8: TEST 6 WITH GARBAGE input_valid DURING COMPUTE");
        $display("==============================");
        apply_real_input(JUNK_CYCLES_DURING_COMPUTE, 3, -1, 4, 1, 5, -9, 2, 6);
        capture_output;
        check_approximate(0, 11.0, 0.0);
        check_approximate(1, 7.192388, -4.121320);
        check_approximate(2, 2.0, 17.0);
        check_approximate(3, -11.192388, -0.121320);
        check_approximate(4, 17.0, 0.0);

        $display("");
        $display("==============================");
        $display("TEST 9: ALL SAMPLES MOST NEGATIVE (|X0| = 2^(INTERNAL_WIDTH-1) corner case)");
        $display("==============================");
        apply_real_input(0, -16, -16, -16, -16, -16, -16, -16, -16);
        capture_output;
        check_exact(0, -128.0, 0.0);
        for (loop_index = 1; loop_index < NUM_BINS; loop_index = loop_index + 1)
            check_exact(loop_index, 0.0, 0.0);

        $display("");
        $display("==============================");
        $display("TEST 10: LOAD ABORT (input_valid drops before the 8th sample)");
        $display("==============================");
        run_abort_test(1);
        run_abort_test(3);
        run_abort_test(7);

        $display("");
        $display("==============================");
        $display("TEST 11: NORMAL FRAME AFTER ABORTS");
        $display("==============================");
        apply_real_input(0, 3, -1, 4, 1, 5, -9, 2, 6);
        capture_output;
        check_approximate(0, 11.0, 0.0);
        check_approximate(1, 7.192388, -4.121320);
        check_approximate(2, 2.0, 17.0);
        check_approximate(3, -11.192388, -0.121320);
        check_approximate(4, 17.0, 0.0);

        $display("");
        $display("==============================");
        $display("TEST 12: RANDOM FRAMES vs EXACT DFT");
        $display("==============================");
        run_random_frames(RANDOM_MODE_UNIFORM);
        run_random_frames(RANDOM_MODE_EXTREMES);
        run_random_frames(RANDOM_MODE_SMALL);

        $display("");
        $display("==============================");
        if (fail_count == 0)
            $display("ALL %0d CHECKS PASSED", pass_count);
        else
            $display("%0d CHECKS FAILED, %0d passed", fail_count, pass_count);
        $display("==============================");
        $display("");
        #(4 * CLOCK_HALF_PERIOD_NS);
        $finish;
    end
endmodule
