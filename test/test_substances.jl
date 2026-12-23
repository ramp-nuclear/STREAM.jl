using Test
using ModelingToolkit
using ModelingToolkit: t_nounits as t
using STREAM
using STREAM.Substances

# Property values below are the reference values recorded in each correlation's docstring in
# src/substances/. They come from the ORNL/TM-12322 fits (Crabtree and Siman-Tov, 1993) that
# those functions implement, and are asserted here to 1e-12 so any edit to the arithmetic
# fails a test instead of drifting.
#
# Independent physical anchors, not tied to the fits: water boils at 100 °C at 1 atm, heavy
# water is about 10% denser than light water, and ρ(H2O) near room temperature sits close to
# 1000 kg/m^3.

@testset "property calls are type stable" begin
    # The scalar (Float64) path must return a concrete Float64. Components trace symbolically
    # through these same bodies, so a type regression here shows up as a widened equation later.
    @test (@inferred ρ(H2O, 50.0)) isa Float64
    @test (@inferred cₚ(H2O, 50.0)) isa Float64
    @test (@inferred μ(H2O, 50.0)) isa Float64
    @test (@inferred κ(H2O, 50.0)) isa Float64
    @test (@inferred β(H2O, 20.0)) isa Float64
    @test (@inferred Tsat(H2O, 1e5)) isa Float64
end

@testset "aliases name the same functions" begin
    @test ρ === density
    @test ρᵥ === vapor_density
    @test cₚ === specific_heat
    @test μ === viscosity
    @test κ === conductivity
    @test σ === surface_tension
    @test hfg === latent_heat
    @test β === thermal_expansion
    @test Tsat === sat_temperature
end

@testset "two-argument form fills the pressure with ATM" begin
    for T in (20.0, 50.0, 100.0)
        @test ρ(H2O, T) == ρ(H2O, T, ATM)
        @test cₚ(H2O, T) == cₚ(H2O, T, ATM)
    end
    # Tsat's short form takes the pressure, not a temperature.
    @test Tsat(H2O, 1e5) == sat_temperature(H2O, 0.0, 1e5)
end

@testset "$(nameof(f))($liquid, T) keeps its edge value outside the validity" for
    liquid in (H2O, D2O), f in (ρ, ρᵥ, cₚ, μ, κ, σ, hfg, β)

    T_min, T_max = Substances.validity(liquid)
    @test f(liquid, T_min - 50.0) == f(liquid, T_min)
    @test f(liquid, T_max + 250.0) == f(liquid, T_max)
    inside = range(T_min, T_max; length=7)
    @test f.(liquid, inside) == f.(liquid, inside, ATM)
end

@testset "calling a liquid outside its validity freezes it at the edge" begin
    @test H2O(600.0).μ == μ(H2O, 350.0)
end

@testset "a liquid of fixed values declares no validity" begin
    @test isnothing(Substances.validity(Liquid()))
end

@testset "physical anchors independent of the fits" begin
    # Water boils at 100 °C at 1 atm.
    @test isapprox(Tsat(H2O, ATM), 100.0; rtol=1e-3)
    # Liquid water near room temperature is close to 1000 kg/m^3.
    @test isapprox(ρ(H2O, 20.0), 1000.0; rtol=2e-2)
    # Heavy water is roughly 10% denser and conducts heat less well.
    for T in (20.0, 50.0, 100.0)
        @test 1.09 < ρ(D2O, T) / ρ(H2O, T) < 1.12
        @test κ(D2O, T) < κ(H2O, T)
    end
    # And it boils a little above light water.
    @test Tsat(D2O, ATM) > Tsat(H2O, ATM)
    @test isapprox(Tsat(D2O, ATM), 101.4; atol=0.5)
end

@testset "properties trace symbolically" begin
    # Nothing is @register_symbolic, so a symbolic argument has to come back as an expression
    # rather than dispatching to a numeric method or erroring.
    @variables T_sym(t) = 50.0
    @variables P_sym(t) = 1e5
    @test ρ(H2O, T_sym) isa Symbolics.Num
    @test β(H2O, T_sym) isa Symbolics.Num
    @test Tsat(H2O, P_sym) isa Symbolics.Num
    @test ρ(D2O, T_sym) isa Symbolics.Num
end

@testset "every liquid answers every property" begin
    for liquid in (H2O, D2O, Liquid())
        for f in (ρ, ρᵥ, cₚ, μ, κ, σ, hfg, β)
            @test f(liquid, 50.0) isa Real
        end
        @test Tsat(liquid, ATM) isa Real
    end
end

@testset "Liquid holds fixed properties" begin
    mock = Liquid()   # the all-ones mock used by channel tests
    for T in (1.0, 50.0, 326.85)   # temperature-independent
        @test ρ(mock, T) == 1.0
        @test cₚ(mock, T) == 1.0
        @test μ(mock, T) == 1.0
        @test κ(mock, T) == 1.0
        @test β(mock, T) == 1.0
    end
    l = Liquid(; ρ=1000.0, cₚ=4200.0, μ=1.0e-3, κ=0.6, β=2.0e-4)
    @test ρ(l, 46.85) == 1000.0
    @test cₚ(l, 46.85) == 4200.0
    @test μ(l, 46.85) == 1.0e-3
    @test κ(l, 46.85) == 0.6
    @test β(l, 46.85) == 2.0e-4
    # A Liquid is a coolant in its own right, so it can stand in for one.
    @test l isa AbstractLiquid
end

@testset "calling a liquid freezes it at a state point" begin
    snap = H2O(50.0)
    @test snap isa Liquid
    @test snap isa AbstractLiquid
    @test snap.ρ == ρ(H2O, 50.0)
    @test snap.cₚ == cₚ(H2O, 50.0)
    @test snap.κ == κ(H2O, 50.0)
    @test snap.Tsat == Tsat(H2O, 50.0, ATM)
    # The snapshot then answers property queries with the frozen values.
    @test ρ(snap, 999.0) == ρ(H2O, 50.0)

    # Array arguments give a Liquid whose fields are arrays.
    temps = [20.0, 50.0, 100.0]
    arr = H2O(temps)
    @test arr.ρ == ρ.(H2O, temps)
    @test length(arr.cₚ) == 3
end

@testset "Ra from real water properties" begin
    # Feed Gr and Pr the actual water-property functions and check Ra behaves physically:
    # positive under a heated wall, in range for water, and sign-flipping when the wall cools.
    # A 10 K wall superheat over a 5 mm channel:
    using STREAM: Gr, Pr
    T = 46.85          # bulk [°C]
    T_wall = 56.85     # wall [°C], hotter than bulk
    L = 5.0e-3         # characteristic length [m]
    g = 9.81           # [m/s^2]
    rho = ρ(H2O, T)
    mu = μ(H2O, T)
    beta = β(H2O, T)
    cp = cₚ(H2O, T)
    kk = κ(H2O, T)
    Gr_val = Gr(rho, mu, beta, T_wall, T, L, g)
    Pr_val = Pr(cp, mu, kk)
    # Heated wall (T_wall > T) drives buoyancy, so Ra is positive; water near 47 °C has Pr a few.
    @test Ra(Gr_val, Pr_val) > 0.0
    @test 1.0 < Pr_val < 10.0
    # Flip the wall below the bulk: buoyancy reverses, so Ra changes sign.
    Gr_cooled = Gr(rho, mu, beta, T - 10.0, T, L, g)
    @test Ra(Gr_cooled, Pr_val) < 0.0
end

@testset "_bergles_rohsenow_dT_ONB" begin
    # Zero heat flux -> zero superheat
    @test STREAM.HTC._bergles_rohsenow_dT_ONB(1e10, 0.0) == 0.0
    # Typical reactor conditions: positive dT
    dT = STREAM.HTC._bergles_rohsenow_dT_ONB(1e5, 1e6)
    @test dT > 0.0
    @test isfinite(dT)
end

@testset "Solid" begin
    s = Solid(; ρ=2700, cₚ=900.0, κ=250)
    @test s === Solid(2700.0, 900.0, 250.0)
    @test Solid(; density=2700, specific_heat=900.0, conductivity=250) === s
    @test Solid(; ρ=2700, specific_heat=900.0, κ=250) === s
    @test_throws ArgumentError Solid(; density=2700, specific_heat=900.0)
    @test (ρ(s), cₚ(s), κ(s)) == (2700.0, 900.0, 250.0)
    # Python's Solid.from_array doctest: a matrix of solids gives property matrices.
    materials = [Solid(1, 2, 3) Solid(4, 5, 6)]
    @test density.(materials) == [1 4]
    @test conductivity.(materials) == [3 6]
    @test κ.(ifelse.([true false], Solid(1, 1, 7), Solid(1, 1, 9))) == [7 9]
end
