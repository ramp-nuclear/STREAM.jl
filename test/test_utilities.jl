using Test
using Random
using STREAM
using STREAM.Utilities
using STREAM.Components: Pump, HeatExchanger, Channel, _BoundariesKey
using STREAM.Assemblies: inseries
using ModelingToolkit: @named, mtkcompile, setmetadata

@isdefined(build_loop) || include("fixtures.jl")

# Seed locally so the random-matrix invariants below are reproducible when this file runs on its
# own, not only under runtests.jl (which seeds for the whole suite via preamble.jl).
Random.seed!(20260620)

# Invariants for the rebin / cosine helpers. We check that extensive rebinning
# preserves the total and intensive rebinning preserves the value; per-cell
# numbers can differ at ULP between separable-pass orderings, which is fine.
# Inputs are trusted, so there are no negative / NaN / shape-mismatch tests.

@testset "split-a-cell contract (extensive halves, intensive copies)" begin
    # Splitting one cell in two: an amount halves, a value copies.
    @test rebin_extensive([10.0], 2) == [5.0, 5.0]
    @test rebin_intensive([10.0], 2) == [10.0, 10.0]
    # Merging two cells: amounts add, values average.
    @test rebin_extensive([3.0, 7.0], 1) == [10.0]
    @test rebin_intensive([3.0, 7.0], 1) == [5.0]
end

@testset "rebin_extensive identity (target_shape == size(M))" begin
    # Strict equality on a random 4x6 Float64 matrix.
    M = rand(4, 6)
    out = rebin_extensive(M, size(M))
    @test out == M
    @test eltype(out) === Float64
    @test size(out) == (4, 6)
end

@testset "rebin_extensive sum-conservation across all reshape regimes" begin
    rtol = 1e-12

    # (a) identity 4x4 -> 4x4
    M = rand(4, 4)
    @test isapprox(sum(rebin_extensive(M, (4, 4))), sum(M); rtol=rtol)

    # (b) integer up 3x3 -> 9x9
    M = rand(3, 3)
    @test isapprox(sum(rebin_extensive(M, (9, 9))), sum(M); rtol=rtol)

    # (c) integer down 9x9 -> 3x3
    M = rand(9, 9)
    @test isapprox(sum(rebin_extensive(M, (3, 3))), sum(M); rtol=rtol)

    # (d) non-integer up 5x5 -> 7x3
    M = rand(5, 5)
    @test isapprox(sum(rebin_extensive(M, (7, 3))), sum(M); rtol=rtol)

    # (e) non-integer down 4x6 -> 7x5
    M = rand(4, 6)
    @test isapprox(sum(rebin_extensive(M, (7, 5))), sum(M); rtol=rtol)

    # (f) 1xN row degenerate: 1x8 -> 1x3 and 1x8 -> 5x8
    M = rand(1, 8)
    @test isapprox(sum(rebin_extensive(M, (1, 3))), sum(M); rtol=rtol)
    @test isapprox(sum(rebin_extensive(M, (5, 8))), sum(M); rtol=rtol)

    # (g) Nx1 column degenerate: 8x1 -> 3x1 and 8x1 -> 8x5
    M = rand(8, 1)
    @test isapprox(sum(rebin_extensive(M, (3, 1))), sum(M); rtol=rtol)
    @test isapprox(sum(rebin_extensive(M, (8, 5))), sum(M); rtol=rtol)

    # (h) all-zeros: zeros(4,6) -> 7x5  (sum stays zero)
    M = zeros(4, 6)
    @test sum(rebin_extensive(M, (7, 5))) == 0.0

    # (i) all-ones: ones(4,6) -> 7x5  (sum = 24)
    M = ones(4, 6)
    @test isapprox(sum(rebin_extensive(M, (7, 5))), sum(M); rtol=rtol)
end

@testset "rebin_extensive uniform input scales by area ratio" begin
    # rebin_extensive(ones(a,b), (c,d)) == (a*b / (c*d)) * ones(c,d)
    a, b = 3, 4
    c, d = 7, 5
    out = rebin_extensive(ones(a, b), (c, d))
    expected = (a * b) / (c * d)
    @test size(out) == (c, d)
    @test all(isapprox.(out, expected; rtol=1e-12))
end

@testset "rebin_intensive keeps a constant field constant across reshapes" begin
    rtol = 1e-12
    @test all(isapprox.(rebin_intensive(ones(4), 4), 1.0; rtol=rtol))   # 4 -> 4
    @test all(isapprox.(rebin_intensive(ones(3), 9), 1.0; rtol=rtol))   # up 3 -> 9
    @test all(isapprox.(rebin_intensive(ones(9), 3), 1.0; rtol=rtol))   # down 9 -> 3
    @test all(isapprox.(rebin_intensive(ones(7), 13), 1.0; rtol=rtol))  # up 7 -> 13
    @test all(isapprox.(rebin_intensive(ones(13), 7), 1.0; rtol=rtol))  # down 13 -> 7
end

@testset "rebin_intensive preserves the average" begin
    # Each target cell holds the area-weighted average of the source it covers,
    # so the average over the whole vector is unchanged: sum(out)/M == sum(v)/N.
    rtol = 1e-12
    for (N, M) in ((4, 4), (3, 9), (9, 3), (7, 13), (13, 7))
        v = rand(N)
        @test isapprox(sum(rebin_intensive(v, M)) / M, sum(v) / N; rtol=rtol)
    end
end

@testset "rebin_intensive n -> n is the identity" begin
    v = [1.0, 2.0, 3.0, 4.0]
    @test rebin_intensive(v, 4) == v
end

@testset "rebin_intensive 2D preserves the average" begin
    rtol = 1e-12
    for (src, tgt) in (((3, 5), (9, 15)), ((9, 15), (3, 5)), ((7, 7), (13, 11)))
        M = rand(src...)
        out = rebin_intensive(M, tgt)
        @test isapprox(sum(out) / prod(tgt), sum(M) / prod(src); rtol=rtol)
    end
end

@testset "non-uniform edges (extensive sum, intensive value)" begin
    rtol = 1e-12
    src = [0.0, 0.2, 0.5, 1.0]   # 3 unequal source cells
    tgt = [0.0, 0.5, 1.0]        # 2 uniform target cells
    v = [10.0, 20.0, 30.0]

    # extensive: total preserved even on a non-uniform source
    @test isapprox(sum(rebin_extensive(v, src, tgt)), sum(v); rtol=rtol)
    # intensive: a constant field stays constant on any grid
    @test all(isapprox.(rebin_intensive(fill(7.0, 3), src, tgt), 7.0; rtol=rtol))

    # passing uniform edges reproduces the (v, n) forms exactly
    su = collect(range(0.0, 1.0; length=4))
    tu = collect(range(0.0, 1.0; length=3))
    @test isapprox(rebin_extensive(v, su, tu), rebin_extensive(v, 2); rtol=rtol)
    @test isapprox(rebin_intensive(v, su, tu), rebin_intensive(v, 2); rtol=rtol)
end

@testset "cosine_shape" begin
    # Anchors printed by Python STREAM's stream.utilities.cosine_shape on the same inputs.
    # Python finds the peaking angle with fsolve and this bisects for it, so the two agree
    # to fsolve's tolerance rather than to the last bit.
    @test cosine_shape(range(0.0, 1.0; length=6)) ≈ [
        0.09549150281252626, 0.24999999999999997, 0.3090169943749475,
        0.2499999999999999, 0.0954915028125262,
    ] rtol = 1e-7
    @test cosine_shape(range(0.0, 0.6; length=11), 1.4) ≈ [
        0.04594463731709827, 0.07994795366670494, 0.1079641244313111, 0.1278950734825248,
        0.1382482111023611, 0.1382482111023611, 0.1278950734825248, 0.1079641244313111,
        0.079947953666705, 0.04594463731709821,
    ] rtol = 1e-7
    @test cosine_shape(range(0.0, 1.0; length=5), 1.5; xmax=0.4) ≈ [
        0.2491934396660564, 0.3652971913139152, 0.286423540464809, 0.05467130400998441,
    ] rtol = 1e-7
    @test cosine_shape([0.0, 0.1, 0.35, 0.6], 1.2) ≈ [
        0.13051168102285648, 0.46900098143315344, 0.4004873375439901,
    ] rtol = 1e-7

    # Shares of the whole, on any mesh.
    for x in (range(0.0, 0.6; length=21), [0.0, 0.05, 0.3, 0.55, 0.6])
        @test sum(cosine_shape(x, 1.3)) ≈ 1 rtol = 1e-12
    end

    # The peaking factor is peak over mean: on a fine mesh the hottest cell's share times
    # the number of cells.
    n = 2000
    @test maximum(cosine_shape(range(0.0, 1.0; length=n + 1), 1.4)) * n ≈ 1.4 rtol = 1e-5

    # Flat at 1, symmetric unless moved.
    @test cosine_shape([0.0, 0.2, 0.6, 1.0], 1.0) ≈ [0.2, 0.4, 0.4]
    symmetric = cosine_shape(range(0.0, 1.0; length=11), 1.5)
    @test symmetric ≈ reverse(symmetric)

    @test_throws ArgumentError cosine_shape([0.0, 1.0], 1.7)
    @test_throws ArgumentError cosine_shape([0.0, 1.0], 0.9)
end

@testset "x_boundaries" begin
    # Python's mtr_geometry.x_boundaries for the same arguments.
    @test x_boundaries(2, 3, 0.4e-3, 0.5e-3) ≈
          [0.0, 0.0002, 0.0004, 0.0005666666666666667, 0.0007333333333333333, 0.0009, 0.0011, 0.0013]
    @test x_boundaries(0, 4, 1.0, 2.0) ≈ 0:0.5:2
end

@testset "cell_centers" begin
    @testset "a fixed length, with or without a solution" begin
        sys = build_loop(; n=4)
        @test cell_centers(sys.ch) ≈ [0.075, 0.225, 0.375, 0.525]
        @test cell_centers(solve_steady(sys), sys.ch) ≈ cell_centers(sys.ch)
    end

    @testset "a knob length, read from the solution" begin
        L = @design_knob L = 0.6
        @named pump = Pump(3.0e4)
        @named hx = HeatExchanger(40.0)
        @named ch = Channel(; n=4, geometry=Duct(L, Circular(0.01)), h=5000.0)
        connections = [inseries(pump, hx, ch, pump), pump.inlet.p ~ 1.0e5,
                       ch.T_wall_outer .~ 100.0]
        sys = mtkcompile(assembly(connections, pump, hx, ch; name=:loop))
        @test_throws ArgumentError cell_centers(sys.ch)
        steady = solve_steady(sys, [L => 0.8])
        @test cell_centers(steady, sys.ch) ≈ [0.1, 0.3, 0.5, 0.7]
        transient = solve_transient(sys, steady, [0.0, 1.0]; overrides=[L => 0.8])
        @test cell_centers(transient, sys.ch) ≈ cell_centers(steady, sys.ch)
    end

    @testset "a fixed length beside a knob heated width" begin
        w = @design_knob w = 0.03
        ch = Channel(; name=:ch, n=4, geometry=Duct(0.6, Circular(0.01); heated=w))
        @test cell_centers(ch) ≈ [0.075, 0.225, 0.375, 0.525]
    end

    @testset "cells of unequal length are centered on their own midpoints" begin
        ch = Channel(; name=:ch, n=3, geometry=Duct(1.0, Circular(0.01)))
        # No constructor takes boundaries yet, so record unequal ones on the channel.
        unequal = setmetadata(ch, _BoundariesKey, [0.0, 0.1, 0.4, 1.0])
        @test cell_centers(unequal) ≈ [0.05, 0.25, 0.7]
    end

    @testset "cell_centers refuses a system that is not a channel" begin
        @test_throws ArgumentError cell_centers(Pump(3.0e4; name=:pump))
    end
end

@testset "local_power_shift (Python STREAM's power_perturbations tests)" begin
    shapes = [rand(4, 3) .+ 0.1 for _ in 1:20]
    for (shape, shift) in zip(shapes, range(0.0, 0.99; length=20))
        shifted = local_power_shift(shape, 1 + shift)
        @test sum(shifted) ≈ sum(shape)
        # Nothing to shift against, so nothing moves.
        @test local_power_shift(shape, 1 + shift, 0) == shape
        # At the 100th percentile only the hottest row is raised, by exactly the shift.
        hottest = maximum(sum(shape; dims=2))
        @test maximum(sum(local_power_shift(shape, 1 + shift, 100); dims=2)) ≈ hottest * (1 + shift)
    end
    @test local_power_shift(fill(3.0, 5, 1), 1.5, 40) == fill(3.0, 5, 1)

    # A vector is one column over z.
    axial = [1.0, 2.0, 3.0, 2.0]
    @test local_power_shift(axial, 1.1, 60) == vec(local_power_shift(reshape(axial, :, 1), 1.1, 60))
end
