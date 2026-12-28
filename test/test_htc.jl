using Test
using ModelingToolkit
using OrdinaryDiffEq, SteadyStateDiffEq
using STREAM
using STREAM.Assemblies
using STREAM.Components

const GEOM_MTR = Duct(0.6, Rectangular(0.07, 0.00127))

@testset "HTC models" begin
    Dh, A = hydraulic_diameter(GEOM_MTR), flow_area(GEOM_MTR)
    T_wall, T_bulk, ṁ = 90.0, 40.0, 0.25

    @testset "property basis picks the evaluation temperature" begin
        @test HTC.property_temperature(HTC.AtFilm(), 90.0, 40.0) == 65.0
        @test HTC.property_temperature(HTC.AtBulk(), 90.0, 40.0) == 40.0

        # The basis is not cosmetic: over a 50 °C wall-to-bulk span it moves h by a
        # double-digit percentage, which is exactly the discrepancy the handle exists to
        # let a user control.
        h_film = HTC.DittusBoelter()(T_wall, T_bulk, ṁ, H2O, GEOM_MTR)
        h_bulk = HTC.DittusBoelter(; basis=HTC.AtBulk())(T_wall, T_bulk, ṁ, H2O, GEOM_MTR)
        @test !isapprox(h_film, h_bulk; rtol=1e-3)
        @test abs(h_film - h_bulk) / h_bulk > 0.1

        # Each is the correlation closed by hand at its own temperature.
        for (basis, T_prop) in ((HTC.AtFilm(), 65.0), (HTC.AtBulk(), 40.0))
            Nu_hand = HTC.dittus_boelter(Re(H2O, T_prop, ṁ, A, Dh), Pr(H2O, T_prop))
            h_hand = Nu_hand * κ(H2O, T_prop) / Dh
            @test HTC.DittusBoelter(; basis=basis)(T_wall, T_bulk, ṁ, H2O, GEOM_MTR) ≈ h_hand
        end

        # With no wall-to-bulk difference the two bases have to agree.
        @test HTC.DittusBoelter()(50.0, 50.0, ṁ, H2O, GEOM_MTR) ≈
              HTC.DittusBoelter(; basis=HTC.AtBulk())(50.0, 50.0, ṁ, H2O, GEOM_MTR)
    end

    @testset "every model says where it reads the coolant's properties" begin
        at(htc) = HTC.property_temperature(htc, T_wall, T_bulk)
        film, bulk = HTC.DittusBoelter(), HTC.DittusBoelter(; basis=HTC.AtBulk())
        closure = HTC.FromFunction((args...) -> 5000.0)
        @test at.((film, HTC.Elenbaas())) == (65.0, 65.0)
        @test at.((bulk, HTC.Elenbaas(; basis=HTC.AtBulk()), closure)) == (40.0, 40.0, 40.0)
        @test at(HTC.RegimeDependent(; laminar=bulk, turbulent=film)) == 65.0
        @test at(HTC.Maximal(bulk, film, closure)) == 65.0
        @test at(HTC.Maximal(bulk, closure)) == 40.0
        @test at(HTC.SubcooledBoiling(film, HTC.regime_dependent_q_scb())) == 65.0
        @test at(HTC.SubcooledBoiling(bulk, HTC.regime_dependent_q_scb())) == 40.0

        struct SilentHTC <: HTC.AbstractHTC end
        @test at(SilentHTC()) == 65.0
    end

    @testset "HTC.FromNusselt closes any correlation" begin
        # A bare (Re, Pr) correlation works: the trailing temperatures are absorbed.
        @test HTC.FromNusselt(HTC.constant_Nusselt(; Nu=10.0))(T_wall, T_bulk, ṁ, H2O, GEOM_MTR) ≈
              10.0 * κ(H2O, HTC.film_temperature(T_wall, T_bulk)) / Dh
        # A full one sees the temperatures and the duct.
        seen = Any[]
        record = (Re_v, Pr_v, Tw, Tb, duct) -> (push!(seen, Tw, Tb, duct); 5.0)
        HTC.FromNusselt(record)(T_wall, T_bulk, ṁ, H2O, GEOM_MTR)
        @test seen == [T_wall, T_bulk, GEOM_MTR]
    end

    @testset "named constructors" begin
        @test HTC.ConstantNusselt(; Nu=8.235)(T_wall, T_bulk, ṁ, H2O, GEOM_MTR) ≈
              8.235 * κ(H2O, 65.0) / Dh
        # Python STREAM evaluates its laminar branches at the bulk, so ours default there.
        @test HTC.FullyDevelopedLaminar().basis isa HTC.AtBulk
        @test HTC.DevelopingLaminar(; develop_length=0.3).basis isa HTC.AtBulk
        @test sprint(show, HTC.DevelopingLaminar(; develop_length=0.3)) ==
              "developing laminar, 0.3 m from the entrance, at the bulk temperature"
        @test HTC.DittusBoelter().basis isa HTC.AtFilm
        # A develop length that matters: it must not give the fully-developed answer.
        @test HTC.DevelopingLaminar(; develop_length=0.05)(T_wall, T_bulk, ṁ, H2O, GEOM_MTR) !=
              HTC.FullyDevelopedLaminar()(T_wall, T_bulk, ṁ, H2O, GEOM_MTR)
    end

    @testset "user-defined models" begin
        mine = HTC.FromFunction((Tw, Tb, m, liq, duct) -> 1234.0)
        @test mine(T_wall, T_bulk, ṁ, H2O, GEOM_MTR) == 1234.0
        # A channel hands every model a pressure; one that does not want it ignores it.
        @test mine(T_wall, T_bulk, ṁ, H2O, GEOM_MTR, 2e5) == 1234.0
        @test HTC.DittusBoelter()(T_wall, T_bulk, ṁ, H2O, GEOM_MTR, 2e5) ==
              HTC.DittusBoelter()(T_wall, T_bulk, ṁ, H2O, GEOM_MTR)

        # Subtyping HTC directly is the other way in.
        @test HTC.Maximal(mine, HTC.DittusBoelter())(T_wall, T_bulk, ṁ, H2O, GEOM_MTR) ==
              max(1234.0, HTC.DittusBoelter()(T_wall, T_bulk, ṁ, H2O, GEOM_MTR))
        @test HTC.Maximal(HTC.FromFunction((args...) -> 1.0),
                         HTC.FromFunction((args...) -> 7.0),
                         HTC.FromFunction((args...) -> 3.0))(T_wall, T_bulk, ṁ, H2O, GEOM_MTR) == 7.0
    end

    @testset "HTC.Elenbaas natural convection" begin
        el = HTC.Elenbaas()
        @test el(60.0, 40.0, 0.0, H2O, GEOM_MTR) > 0.0
        # No wall-to-bulk difference means no buoyancy and no heat transfer.
        @test el(40.0, 40.0, 0.0, H2O, GEOM_MTR) ≈ 0.0 atol = 1e-10
        # Python STREAM's Elenbaas_h_spl on the 1.27 mm gap, handed film and bulk properties.
        @test el(60.0, 40.0, 0.0, H2O, GEOM_MTR) ≈ 91.55185723551294 rtol = 1e-8
        el_bulk = HTC.Elenbaas(; basis=HTC.AtBulk())
        @test el_bulk(60.0, 40.0, 0.0, H2O, GEOM_MTR) ≈ 67.6941463465902 rtol = 1e-8
    end

    @testset "HTC.RegimeDependent" begin
        lam = HTC.FromFunction((args...) -> 4.0)
        turb = HTC.FromFunction((args...) -> 100.0)
        rd = HTC.RegimeDependent(; laminar=lam, turbulent=turb,
                                re_bounds=(2000.0, 5000.0))

        # The regime is picked on the bulk Reynolds number, so solve for the flows that put
        # it where each test wants it.
        ṁ_at(Re_target) = Re_target * μ(H2O, T_bulk) * A / Dh
        @test rd(T_wall, T_bulk, ṁ_at(1000.0), H2O, GEOM_MTR) == 4.0
        @test rd(T_wall, T_bulk, ṁ_at(8000.0), H2O, GEOM_MTR) == 100.0
        # A quarter of the way through the band.
        @test rd(T_wall, T_bulk, ṁ_at(2750.0), H2O, GEOM_MTR) ≈ 4.0 + 0.25 * 96.0

        # Selection on bulk Re rather than film Re is observable: at this flow the two
        # differ enough to land on opposite sides of the lower bound.
        Re_bulk = Re(H2O, T_bulk, ṁ_at(1900.0), A, Dh)
        Re_film = Re(H2O, HTC.film_temperature(T_wall, T_bulk), ṁ_at(1900.0), A, Dh)
        @test Re_bulk < 2000.0 < Re_film
        @test rd(T_wall, T_bulk, ṁ_at(1900.0), H2O, GEOM_MTR) == 4.0

        @testset "matches Python's regime_dependent_h_spl" begin
            # ConstantNusselt and Elenbaas default to the film. Python hands its laminar and
            # natural branches bulk properties, so both are rebased to the bulk.
            rd_py = HTC.RegimeDependent(;
                laminar=HTC.ConstantNusselt(; Nu=8.235),
                turbulent=HTC.DittusBoelter(),
                natural=HTC.Elenbaas(),
            )
            @test rd_py.laminar.basis isa HTC.AtBulk
            @test rd_py.natural.basis isa HTC.AtBulk
            @test rd_py.turbulent.basis isa HTC.AtFilm
            for (Re_target, h_python) in ((1000.0, 2080.1105868066074),
                                          (2750.0, 3340.7410324505618),
                                          (8000.0, 16735.795621478403))
                @test rd_py(T_wall, T_bulk, ṁ_at(Re_target), H2O, GEOM_MTR) ≈ h_python rtol = 1e-8
            end
            # Gr/Re² crosses 1 at 2.096 g/s on bulk properties and at 2.467 g/s on film ones.
            # Python reads the switch at the film, so buoyancy already wins at 2.274 g/s.
            @test rd_py(100.0, 40.0, 0.0022739555958189747, H2O, GEOM_MTR) ≈
                  198.75194104185218 rtol = 1e-8
        end

        @testset "natural convection takes over where Gr > Re²" begin
            nc = HTC.FromFunction((args...) -> 999.0)
            rd_nc = HTC.RegimeDependent(; laminar=lam, turbulent=turb, natural=nc, g=G_EARTH)
            # Barely any flow, a hot wall: buoyancy wins.
            @test rd_nc(100.0, 40.0, 1e-6, H2O, GEOM_MTR) == 999.0
            # No flow at all, and flow just reversed through it, where Re is zero or tiny:
            # a hot wall still gives buoyancy, and a wall at the bulk temperature gives
            # neither buoyancy nor flow, so the forced branch stands.
            @test rd_nc(100.0, 40.0, 0.0, H2O, GEOM_MTR) == 999.0
            @test rd_nc(100.0, 40.0, -1e-6, H2O, GEOM_MTR) == 999.0
            @test rd_nc(40.0, 40.0, 0.0, H2O, GEOM_MTR) == 4.0
            # Fast flow: forced convection wins, and the natural branch changes nothing.
            m_fast = ṁ_at(8000.0)
            @test rd_nc(100.0, 40.0, m_fast, H2O, GEOM_MTR) == 100.0
            @test rd_nc(100.0, 40.0, m_fast, H2O, GEOM_MTR) ==
                  rd(100.0, 40.0, m_fast, H2O, GEOM_MTR)
        end
    end

    @testset "HTC.SubcooledBoiling" begin
        q_scb = HTC.regime_dependent_q_scb()
        scb = HTC.SubcooledBoiling(HTC.DittusBoelter(), q_scb)
        P = 1e5

        # Below the onset of nucleate boiling the wrapper is its single-phase model.
        h_spl = HTC.DittusBoelter()(60.0, 40.0, ṁ, H2O, GEOM_MTR)
        @test scb(60.0, 40.0, ṁ, H2O, GEOM_MTR, P) ≈ h_spl
        # Well above it, boiling enhances the coefficient.
        @test scb(150.0, 40.0, ṁ, H2O, GEOM_MTR, P) >
              HTC.DittusBoelter()(150.0, 40.0, ṁ, H2O, GEOM_MTR)
        # With no pressure there is nothing to boil against.
        @test scb(150.0, 40.0, ṁ, H2O, GEOM_MTR) ≈
              HTC.DittusBoelter()(150.0, 40.0, ṁ, H2O, GEOM_MTR)
        # It wraps any model, not just the default.
        scb_lam = HTC.SubcooledBoiling(HTC.FullyDevelopedLaminar(), q_scb)
        @test scb_lam(60.0, 40.0, ṁ, H2O, GEOM_MTR, P) ≈
              HTC.FullyDevelopedLaminar()(60.0, 40.0, ṁ, H2O, GEOM_MTR)
    end

    @testset "SubcooledBoiling matches Python's wall_heat_transfer_coeff" begin
        # Python STREAM's wall_heat_transfer_coeff with regime_dependent_h_spl and
        # regime_dependent_q_scb: a 135 °C wall over 60 °C coolant at 1.7 bar, at bulk Re
        # 1000, 3500 and 8000. The laminar case boils on Rohsenow's flux, the turbulent one
        # on McAdams.
        scb_py = HTC.SubcooledBoiling(
            HTC.RegimeDependent(;
                laminar=HTC.ConstantNusselt(; Nu=8.235),
                turbulent=HTC.DittusBoelter(),
                natural=HTC.Elenbaas(),
            ),
            HTC.regime_dependent_q_scb(),
        )
        for (ṁ_python, h_python) in ((0.016566504372602292, 25639.32979041299),
                                     (0.05798276530410803, 14842.353394440743),
                                     (0.13253203498081834, 15553.973614960662))
            @test scb_py(135.0, 60.0, ṁ_python, H2O, GEOM_MTR, 1.7e5) ≈ h_python rtol = 1e-8
        end
    end

    @testset "partial_SCB_correction" begin
        factor = HTC.partial_SCB_correction
        # Python STREAM's Bergles_Rohsenhow_partial_SCB on the same fluxes.
        @test factor(1.0e5, 2.0e5, 5.0e4) ≈ 1.8027756377319946 rtol = 1e-12
        @test factor(1.0e5, 1.5e5, 1.0e5) ≈ 1.118033988749895 rtol = 1e-12
        @test factor(3.0e4, 9.0e4, 3.0e4) ≈ 2.23606797749979 rtol = 1e-12
        # No correction below the onset, or without a single-phase flux.
        @test factor(1.0e5, 5.0e4, 1.0e5) == 1.0
        @test factor(0.0, 2.0e5, 5.0e4) == 1.0
        @test factor(-1.0e3, 2.0e5, 5.0e4) == 1.0
        # A single-phase flux that is positive but vanishingly small is the case the floor on
        # the divisor exists for. Without it the ratio overflows and the factor is Inf, which
        # the heat transfer coefficient would inherit.
        @test isfinite(factor(1.0e-300, 2.0e5, 5.0e4))
        @test factor(1.0e-300, 2.0e5, 5.0e4) >= 1.0
    end
end

@testset "a user-defined HTC drives a compiled channel" begin
    n = 3
    T_inlet, T_wall_bc, h_fixed = 40.0, 100.0, 7500.0
    geom = Duct(0.6, Circular(0.01))

    @named pump_u = Pump(3.0e4)
    @named cac_u = ChannelAndContacts(;
        n=n, geometry=geom, htc=HTC.FromFunction((Tw, Tb, m, liq, duct) -> h_fixed)
    )
    @named bc_u = HeatExchanger(T_inlet)
    @named wall = ConstantTemperature(T_wall_bc; n=n)
    conns = [
        inseries(pump_u, bc_u, cac_u, pump_u),
        faces((wall, :thermal) => (cac_u, :thermal_outer)),
        pump_u.inlet.p ~ 1.0e5,
    ]
    @mtkcompile ssys_u = assembly(conns, pump_u, bc_u, cac_u, wall)
    sol_u = solve_steady(ssys_u)

    @test sol_u.retcode == ReturnCode.Success
    @test all(isapprox.(sol_u[ssys_u.cac_u.h_tc_outer], h_fixed; rtol=1e-8))
    # The reported Nusselt number is the one implied by the h in use.
    T_cells = sol_u[ssys_u.cac_u.T]
    Nu_expected = [h_fixed * hydraulic_diameter(geom) / κ(H2O, HTC.film_temperature(T_wall_bc, T_c))
                   for T_c in T_cells]
    @test all(isapprox.(sol_u[ssys_u.cac_u.Nu_outer], Nu_expected; rtol=1e-6))
end

@testset "heat exchanger effectiveness" begin
    # Cr = 1 is a 0/0 in the general counterflow form; the limit has to join it smoothly.
    for N in (0.1, 1.0, 5.0)
        @test HTC.effectiveness(HTC.Counterflow(), N, 1 - 1e-5) ≈
              HTC.effectiveness(HTC.Counterflow(), N, 1.0) rtol = 1e-4
        # One stream of unbounded capacity: both arrangements are 1 - e^{-N}.
        for arr in (HTC.Counterflow(), HTC.ParallelFlow())
            @test HTC.effectiveness(arr, N, 0.0) ≈ 1 - exp(-N)
        end
        @test HTC.effectiveness(HTC.Counterflow(), N, 0.5) >
              HTC.effectiveness(HTC.ParallelFlow(), N, 0.5)
    end
    @test HTC.effectiveness(HTC.ParallelFlow(), 1.0e3, 1.0) ≈ 0.5
    @test HTC._reversed(HTC.Counterflow()) == HTC.ParallelFlow()
    @test_throws ArgumentError HTC.flow_scaled_UA(1.0, 1.0, 1.0; primary_share=1.0)
end
