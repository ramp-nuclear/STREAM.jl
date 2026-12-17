using Test
using ModelingToolkit
using OrdinaryDiffEq: ReturnCode
using STREAM
using STREAM.Assemblies
using STREAM.Components
using STREAM.Components: Channel  # explicit: Base.Channel also exists
using STREAM.Studies
using STREAM.UQ: Uncertainty

"""
    plate_loop() -> System

A 4 by 2 cell fuel plate between two channels, its power, flow and channel gap free to sweep.
"""
function plate_loop()
    gap = @design_knob gap = 0.0024
    thickness = @design_knob thickness = 0.00127
    plate = Slab(; x=[0.0, thickness / 2, thickness], z=range(0.0, 0.6, 5), y=0.063,
                 material=Solid(2700.0, 900.0, 180.0))
    @named fuel = HeatDiffusion(plate; power=2.0e4)
    @named ch = ChannelAndContacts(; n=4, g=-G_EARTH,
                                   geometry=Duct(0.6, Rectangular(0.067, gap); heated=0.063))
    @named cell = symmetric_plate(ch, fuel)
    @named pump = Pump(; ṁ0=0.3)
    @named hx = HeatExchanger(40.0)
    @named loop = assembly([inseries(pump, hx, cell.ch, pump), pump.outlet.p ~ 1.7e5],
                           pump, hx, cell)
    return mtkcompile(loop)
end

const PLATE = plate_loop()
const POWER, FLOW = PLATE.cell.fuel.power, PLATE.pump.ṁ0
const WALL = PLATE.cell.ch.T_wall_left

# The steady coolant rise is Q/(ṁ cp), so the rise over the channel is close to linear in the
# power and gives the answers below a value to be checked against.
rise(sol) = (; rise=sol[PLATE.cell.ch.T_out] - 40.0, wall=sol[WALL])

const STUDY = sweep(PLATE, Pair[], POWER => [1.0e4, 2.0e4, 3.0e4, 4.0e4], FLOW => [0.2, 0.3];
                    output=rise, limits=[:rise => at_most(20.0), :wall => at_most(90.0),
                                         PLATE.cell.fuel.T => at_most(60.0)],
                    labels=[POWER => Label("Power", "kW", 1e-3), FLOW => Label("Flow", "kg/s"),
                            :rise => Label("Coolant rise", "K")])

@testset "a sweep holds what each case's own solve gives" begin
    @test size(STUDY.solutions) == (4, 2)
    @test isempty(holes(STUDY))
    alone = solve_steady(PLATE, [POWER => 3.0e4, FLOW => 0.2])
    rows = table(profile(STUDY, WALL, :wall; at=[POWER => 3.0e4, FLOW => 0.2]))
    @test length(rows) == 8
    @test [r.value for r in rows] ≈ [alone[WALL]; alone[WALL]] rtol = 1e-8
    @test [r.along for r in rows[1:4]] == 1:4
    @test rows[1].cell_fuel_power == 3.0e4
end

@testset "elements of one variable are told apart" begin
    rows = table(collapse(STUDY, WALL[1] => identity, WALL[4] => identity; versus=POWER))
    @test [r.quantity for r in rows[1:2]] ==
          [Symbol("cell_ch_T_wall_left[1]"), Symbol("cell_ch_T_wall_left[4]")]
    @test rows[1].value < rows[2].value
end

@testset "a design knob is swept like a parameter" begin
    gap = only(filter(p -> string(p) == "gap", parameters(PLATE)))
    study = sweep(PLATE, Pair[], gap => [0.0028, 0.0020])
    @test study.levels == [[0.0020, 0.0028]]
    v = [r.value for r in table(collapse(study, PLATE.cell.ch.v => maximum; versus=gap))]
    @test v[1] / v[2] ≈ 0.0028 / 0.0020 rtol = 5e-3
end

@testset "a case with no result is a hole with its reason" begin
    hot(sol) = sol[PLATE.cell.ch.T_out] > 100 ? "too hot" : nothing
    study = sweep(PLATE, Pair[], POWER => [1.0e4, 4.0e4], FLOW => [0.1, 0.3]; check=hot)
    @test holes(study) == [(; cell_fuel_power=4.0e4, pump_ṁ0=0.1, reason="too hot")]
    answer = collapse(study, WALL => maximum; versus=POWER)
    @test length(table(answer)) == 3
    @test only(answer.missed).pump_ṁ0 == 0.1
    @test occursin("too hot", sprint(show, MIME"text/plain"(), study))

    stopped = sweep(PLATE, Pair[], POWER => [1.0e4, 4.0e4]; maxiters=1)
    @test all(h -> occursin("MaxIters", h.reason), holes(stopped))
    @test isempty(table(profile(stopped, WALL)))

    # One case's error is a hole; an error in every case is a mistake in the call.
    picky(sol) = sol.ps[POWER] > 2.0e4 ? error("no margin") : (; a=1.0)
    @test only(holes(sweep(PLATE, Pair[], POWER => [1.0e4, 4.0e4]; output=picky))).reason ==
          "no margin"
    cold(sol) = sol.ps[POWER] < 2.0e4 ? "too cold" : nothing
    @test_throws "always" sweep(PLATE, Pair[], POWER => [1.0e4, 4.0e4]; check=cold,
                                output=_ -> error("always"))
end

@testset "collapse takes the reducer of the limit, or the one given" begin
    given = table(collapse(STUDY, WALL => maximum; versus=POWER))
    from_limit = table(collapse(STUDY, :wall; versus=POWER))
    @test [r.value for r in given] ≈ [r.value for r in from_limit]
    @test [r.value for r in table(collapse(STUDY, :wall => argmax; versus=POWER))] == fill(4, 8)
    @test_throws ArgumentError collapse(STUDY, WALL; versus=POWER)
end

@testset "field puts each value on its cell of the solid" begin
    answer = field(STUDY, PLATE.cell.fuel; at=[POWER => 2.0e4, FLOW => 0.3])
    rows = table(answer)
    @test [r.value for r in rows] == vec(solve_steady(PLATE, [POWER => 2.0e4, FLOW => 0.3])[
        PLATE.cell.fuel.T])
    @test [r.x for r in rows] ≈ repeat([0.25, 0.75] .* 0.00127; inner=4)
    @test [r.z for r in rows] ≈ repeat([0.075, 0.225, 0.375, 0.525], 2)
    @test first(answer.outlines) == [(0.0, 0.0), (0.000635, 0.0), (0.000635, 0.15), (0.0, 0.15)]
    @test_throws ArgumentError field(STUDY, PLATE.cell.fuel; at=[POWER => 2.0e4])
end

@testset "required finds the value that meets the limit" begin
    rows = table(required(STUDY, :rise; solve_for=POWER, versus=FLOW))
    @test [r.pump_ṁ0 for r in rows] == [0.2, 0.3]
    @test !haskey(first(rows), :cell_fuel_power)
    @test all(r -> r.safe === :below, rows)
    # Solved again at the power it gives, the rise is the limit.
    met = [solve_steady(PLATE, [POWER => r.value, FLOW => r.pump_ṁ0]) for r in rows]
    @test [rise(sol).rise for sol in met] ≈ [20.0, 20.0] rtol = 1e-3

    # More flow makes it safer, so the safe side is above.
    flow = table(required(STUDY, :rise; equals=20.0, solve_for=FLOW, versus=POWER))
    @test [r.safe for r in flow] == [:everywhere, :above, :nowhere, :nowhere]
    other = table(required(STUDY, :rise; equals=30.0, solve_for=POWER, versus=FLOW))
    @test [r.value for r in other] ≈ [r.value for r in rows] .* 1.5 rtol = 0.02
    @test_throws ArgumentError required(STUDY, WALL; solve_for=POWER, versus=FLOW)
    @test_throws ArgumentError required(STUDY, :rise; solve_for=POWER, versus=FLOW,
                                        at=[FLOW => 0.2])
end

@testset "required says where the limit lies when no case meets it" begin
    low = table(required(STUDY, :rise; equals=200.0, solve_for=POWER, versus=FLOW))
    @test all(r -> (r.safe, r.beyond) == (:everywhere, :above) && isnan(r.value), low)
    high = table(required(STUDY, :rise; equals=1.0, solve_for=POWER, versus=FLOW))
    @test all(r -> (r.safe, r.beyond) == (:nowhere, :below), high)
    @test occursin("safe throughout; heading to it above", sprint(
        show, MIME"text/plain"(),
        required(STUDY, :rise; equals=200.0, solve_for=POWER, versus=FLOW)))
end

@testset "the end a curve heads to its target on" begin
    # It falls and then rises: the endpoints alone would say it only rises.
    @test Studies._heading([1.0, 2.0, 3.0], [2.0, 1.0, 5.0], 6.0) === :above
    @test Studies._heading([1.0, 2.0, 3.0], [5.0, 1.0, 1.5], 6.0) === :below
    @test Studies._heading([1.0, 2.0, 3.0], [3.0, 2.0, 1.0], 6.0) === :below
    @test Studies._heading([1.0, 2.0], [3.0, 3.0], 6.0) === :none
    @test Studies._heading([1.0], [3.0], 6.0) === :none
end

@testset "the safe side is read from the whole curve" begin
    passing(y, limit=at_least(1.0)) =
        Tuple(Studies._passing(1.0:length(y), y, limit, limit.value))
    @test passing([3.0, 0.0, -1.0]) == (1.0 + 2 / 3, :below)
    @test passing([3.0, 0.0, -1.0], at_most(1.0)) == (1.0 + 2 / 3, :above)
    @test passing([0.0, 2.0]) == (1.5, :above)
    # Safe at both ends and not in the middle, so neither side of the first crossing is right.
    @test passing([2.0, 0.0, 2.0]) == (1.5, :mixed)
    # Touching the limit passes nothing.
    @test isequal(passing([2.0, 1.0, 2.0]), (NaN, :everywhere))
    @test isequal(passing([0.0, 1.0, 0.0]), (NaN, :nowhere))
    @test passing([2.0, 0.0, 1.0, 0.0]) == (1.5, :below)
    # Along the limit, the safe range reaches to the end of the run.
    @test passing([2.0, 1.0, 1.0, 0.0]) == (3.0, :below)
    @test isequal(passing([1.0, 1.0]), (NaN, :everywhere))
    @test isequal(passing(Float64[]), (NaN, :unsolved))
end

@testset "a value that is not finite is left out of the curve" begin
    meet(y) = Studies._meet((; x=[1.0, 2.0, 3.0], nominal=y, lower=y, upper=y), :nominal,
                            at_least(1.0), 1.0)
    row = meet([2.0, NaN, 0.0])
    @test (row.value, row.safe, row.gaps, row.across_hole) == (2.0, :below, 1, true)
    row = meet([Inf, 0.5, 0.2])
    @test (row.safe, row.beyond, row.from) == (:nowhere, :below, 2.0)
    @test meet([NaN, 2.0, 3.0]).safe === :everywhere
    @test meet([2.0, NaN, 3.0]).gaps == 1
    @test meet(fill(NaN, 3)).safe === :unsolved
end

@testset "binding refuses a safe range that one value cannot bound" begin
    row(quantity, value, safe) = (; quantity, value, safe)
    met = Studies._first_met
    @test met([row(:a, 3.0, :below), row(:b, 2.0, :below)]).quantity === :b
    @test met([row(:a, 3.0, :above), row(:b, 2.0, :above)]).quantity === :a
    @test met([row(:a, 3.0, :below), row(:b, NaN, :everywhere)]).quantity === :a
    @test met([row(:a, 3.0, :below), row(:b, NaN, :nowhere)]).quantity === :b
    @test met([row(:a, NaN, :everywhere)]).safe === :everywhere
    @test_throws ArgumentError met([row(:a, 3.0, :below), row(:b, 2.0, :above)])
    @test_throws ArgumentError met([row(:a, 3.0, :mixed), row(:b, 5.0, :above)])
end

@testset "crossings between, on and past the points" begin
    @test crossings([1.0, 2.0, 3.0], [1.0, 2.0, 3.0], 2.0) == [2.0]
    @test crossings([1.0, 2.0, 3.0], [1.0, 2.0, 3.0], 2.5) == [2.5]
    @test isempty(crossings([1.0, 2.0], [1.0, 2.0], 3.0))
    @test isempty(crossings(Float64[], Float64[], 3.0))
end

@testset "a crossing read across a hole says so" begin
    skip(sol) = sol.ps[POWER] ≈ 2.0e4 ? "left out" : nothing
    study = sweep(PLATE, Pair[], POWER => [1.0e4, 2.0e4, 3.0e4], FLOW => [0.3]; output=rise,
                  check=skip, limits=[:rise => at_most(15.0)])
    row = only(table(required(study, :rise; solve_for=POWER, versus=FLOW)))
    @test row.across_hole
    @test 1.0e4 < row.value < 3.0e4
end

@testset "binding keeps the limit met first" begin
    answer = required(STUDY, :rise, :wall; solve_for=POWER, versus=FLOW)
    first_met = table(binding(answer))
    rows = table(answer)
    for r in first_met
        mine = filter(q -> q.pump_ṁ0 == r.pump_ṁ0 && !isnan(q.value), rows)
        @test r.value == minimum(q.value for q in mine)
    end
    @test length(first_met) == 2
    # No declared limit: it needs a reducer, and has no safe side to bind by.
    @test_throws ArgumentError required(STUDY, WALL; equals=90.0, solve_for=POWER)
    wall = required(STUDY, WALL => maximum; equals=90.0, solve_for=POWER)
    @test [r.value for r in table(wall)] ≈ [r.value for r in rows if r.quantity === :wall]
    @test_throws ArgumentError binding(wall)
end

@testset "a conservative bound meets the limit before the nominal curve" begin
    study = sweep(PLATE, Pair[], POWER => [1.0e4, 2.0e4, 3.0e4], FLOW => [0.3]; output=rise,
                  limits=STUDY.limits,
                  uncertainties=[POWER => Uncertainty(; systematic_relative=0.1)])
    r = last(table(collapse(study, :rise; versus=POWER)))
    # The rise is proportional to the power, so it carries the power's 10%.
    @test r.upper / r.nominal ≈ 1.1 rtol = 5e-3
    nominal = only(table(required(study, :rise; equals=12.0, solve_for=POWER, versus=FLOW)))
    careful = only(table(required(study, :rise; equals=12.0, solve_for=POWER, versus=FLOW,
                                  bound=:conservative)))
    @test careful.bound === :upper
    @test careful.value ≈ nominal.value / 1.1 rtol = 5e-3
    @test careful.nominal == nominal.value
    @test_throws ArgumentError collapse(study, WALL => maximum; versus=POWER, bound=:upper)
    @test_throws ArgumentError collapse(STUDY, :rise; versus=POWER, bound=:conservative)
    labelled = :rise => last => Label("Outlet rise", "K")
    @test_throws "pass :lower or :upper" collapse(study, labelled; versus=POWER,
                                                  bound=:conservative)
    @test_throws "pass :lower or :upper" required(study, labelled; equals=12.0,
                                                  solve_for=POWER, bound=:conservative)
end

@testset "a question names what it cannot find" begin
    @test_throws "twice" collapse(STUDY, :rise => minimum, :rise => maximum; versus=POWER)
    @test_throws "no values" sweep(PLATE, Pair[], POWER => Float64[])
    @test_throws "t = 0" sweep(PLATE, Pair[], POWER => [1.0e4]; output=rise, t=3.0,
                               uncertainties=[POWER => Uncertainty(; systematic_relative=0.1)])
    @test_throws "not swept" collapse(STUDY, :rise; versus=PLATE.cell.ch.T_in)
    @test_throws "its values are" profile(STUDY, WALL; at=[FLOW => 0.25])
    @test_throws "no output" profile(STUDY, :osv)
    @test_throws "is not a parameter" sweep(PLATE, Pair[], PLATE.cell.ch.T_out => [1.0])
end

# The figures, drawn by the Makie extension. A drawn layer is read back from what `plot!`
# returns and from the plots in the axis.
if Base.find_package("CairoMakie") === nothing
    @warn "CairoMakie is not installed in this environment, so the figures are not tested"
else
    using CairoMakie: CairoMakie, Makie

    const FIGURES = Base.get_extension(STREAM, :STREAMMakieExt)
    const DRY = let out(sol) = sol[PLATE.cell.ch.T_out] > 55 ? "too hot" : nothing
        sweep(PLATE, Pair[], POWER => [1.0e4, 2.0e4, 3.0e4], FLOW => [0.2, 0.3];
              output=rise, check=out, limits=STUDY.limits, labels=STUDY.labels)
    end

    draw(answer; kwargs...) = Makie.plot!(Makie.Axis(Makie.Figure()[1, 1]), answer; kwargs...)
    axis_of(fig) = first(filter(b -> b isa Makie.Axis, fig.content))
    legend_texts(drawn) = reduce(vcat, (b.texts for b in legend_blocks(drawn)); init=String[])
    count_of(T, ax) = count(p -> p isa T, ax.scene.plots)

    by_power = collapse(STUDY, :rise; versus=POWER)
    map_ = collapse(STUDY, :rise; versus=(POWER, FLOW))
    allowed = required(STUDY, :rise, :wall; solve_for=POWER, versus=FLOW)

    @testset "every layer of a $(nameof(typeof(answer))) renders" for answer in (
        profile(STUDY, :wall; at=[FLOW => 0.3]), by_power, map_, allowed, binding(allowed),
        field(STUDY, PLATE.cell.fuel; at=[POWER => 2.0e4, FLOW => 0.3]),
        collapse(DRY, :rise; versus=(POWER, FLOW)),
    )
        fig = Makie.plot(answer; shade=true)
        @test !allequal(Makie.colorbuffer(fig))
    end

    @testset "lines are the rows of the table in the units of their labels" begin
        drawn = draw(by_power; color=FLOW)
        slow = filter(r -> r.pump_ṁ0 == 0.2, table(by_power))
        line = first(drawn.lines)
        @test line.x ≈ [10, 20, 30, 40]
        @test line.y ≈ [r.value for r in slow]
        @test legend_texts(drawn) == ["0.2", "0.3"]
        ax = axis_of(Makie.plot(by_power))
        @test (ax.xlabel[], ax.ylabel[]) == ("Power [kW]", "max Coolant rise [K]")
    end

    @testset "what varies takes the next free channel" begin
        both = collapse(STUDY, :rise, :wall; versus=POWER)
        channels(drawn) = [s.channel => s.column for s in drawn.styles]
        labels = [:rise => Label("Rise", "K"), :wall => Label("Wall", "K")]
        same_unit = Sweep(STUDY.ssys, STUDY.parameters, STUDY.levels, STUDY.solutions,
                          STUDY.outputs, STUDY.banded, STUDY.limits, Pair[labels...])
        alike = collapse(same_unit, :rise, :wall; versus=POWER)
        @test channels(draw(alike)) == [:color => :quantity, :linestyle => :pump_ṁ0]
        @test channels(draw(alike; color=FLOW)) == [:color => :pump_ṁ0, :linestyle => :quantity]
        @test channels(draw(alike; col=FLOW)) == [:color => :quantity]
        @test_throws "different units" draw(both)
    end

    @testset "a panel for each value of col, with one legend" begin
        fig = Makie.plot(by_power; col=FLOW)
        axes = filter(b -> b isa Makie.Axis, fig.content)
        @test [ax.title[] for ax in axes] == ["Flow = 0.2 kg/s", "Flow = 0.3 kg/s"]
        @test count(b -> b isa Makie.Legend, fig.content) == 1
    end

    @testset "a layer is left out, drawn or changed" begin
        ax(; kwargs...) = axis_of(Makie.plot(by_power; kwargs...))
        @test count_of(Makie.HLines, ax()) == 1
        @test count_of(Makie.HLines, ax(; limit=false)) == 0
        @test count_of(Makie.Poly, ax()) == 0
        @test count_of(Makie.Poly, ax(; shade=true)) == 1
        @test count_of(Makie.Lines, ax(; lines=false)) == 0
        wide = ax(; lines=(; linewidth=7))
        @test all(p -> p.linewidth[] == 7, filter(p -> p isa Makie.Lines, wide.scene.plots))
        @test ax(; axis=(; title="Mine")).title[] == "Mine"
    end

    @testset "a keyword nothing takes is an error that lists those it could be" begin
        @test_throws "shade has no alhpa; it takes color, alpha" Makie.plot(by_power;
                                                                            shade=(; alhpa=1))
        @test_throws "takes no shde" Makie.plot(by_power; shde=true)
        @test_throws "takes no color" Makie.plot(map_; color=FLOW)
        @test_throws "not false" Makie.plot(map_; contour=false)
        @test_throws "not :red" Makie.plot(by_power; limit=:red)
        @test_throws "the look has no shde" look!(; shde=(; alpha=1))
    end

    @testset "look! changes what it names and can be put back" begin
        saved = look()
        look!(; shade=(; alpha=0.5), ink="black")
        @test look().shade == merge(saved.shade, (; alpha=0.5))
        @test look().ink == "black"
        @test look().limit == saved.limit
        look!(; saved...)
        @test look() == saved
    end

    @testset "a reducer's own label names what required asks for" begin
        last_rise = required(STUDY, :rise => last => Label("Outlet rise", "K"); equals=12.0,
                             solve_for=POWER, versus=FLOW)
        @test occursin("Outlet rise at", sprint(show, MIME"text/plain"(), last_rise))
        @test all(r -> r.safe === :unknown, table(last_rise))
        @test axis_of(Makie.plot(last_rise)).title[] == "Outlet rise = 12 K"
        both = collapse(STUDY, :rise => last => Label("Outlet rise", "K"),
                        :wall => last => Label("Outlet wall", "K"); versus=POWER, at=FLOW => 0.2)
        @test "Outlet rise" in legend_texts(draw(both))
    end

    @testset "a result with its own label is not held to the quantity's limit" begin
        outlet = :rise => last => Label("Outlet rise", "K")
        @test_throws "pass equals" required(STUDY, outlet; solve_for=POWER, versus=FLOW)
        asked = required(STUDY, outlet; equals=12.0, solve_for=POWER, versus=FLOW)
        @test_throws "nothing drawn has a limit" Makie.plot(asked; shade=true)
        @test_throws "label of its own" binding(asked)
    end

    @testset "a limit is drawn where its quantity is, and not on a position" begin
        position = collapse(STUDY, :wall => argmax => Label("Hottest cell"); versus=POWER)
        ax = axis_of(Makie.plot(position))
        @test count_of(Makie.HLines, ax) == 0
        @test ax.ylabel[] == "Hottest cell"
        @test_throws "nothing drawn has a limit" Makie.plot(position; shade=true)
        @test count_of(Makie.HLines, axis_of(Makie.plot(collapse(STUDY, :wall => last;
                                                                 versus=POWER)))) == 1
        drawn = draw(by_power)
        ax = Makie.Axis(Makie.Figure()[1, 1])
        limit!(ax, drawn)
        @test only(ax.scene.plots)[1][] == 20
        @test last(legend_texts(drawn)) == "Coolant rise = 20 K"
    end

    # One row of an answer at a flow. The solved powers are 10 to 40 kW.
    row(flow, value, safe; quantity=:rise, from=1.0e4, to=4.0e4, beyond=:none, target=20.0,
        crossings=[value], across_hole=false) =
        (; pump_ṁ0=flow, quantity, target, value, safe, crossings, from, to, beyond, across_hole,
         lower=NaN, upper=NaN)
    wall(args...; kwargs...) = row(args...; quantity=:wall, target=90.0, kwargs...)
    function answer(rows...)
        quantities = Any[unique(r.quantity for r in rows)...]
        labels = Any[nothing for _ in quantities]
        return Required(STUDY, NamedTuple[rows...], quantities, labels, POWER, FLOW, Pair[],
                        :nominal, 1.0)
    end
    region(rows...) = FIGURES._clear_region(draw(answer(rows...)))

    @testset "what is clear is safe for every quantity" begin
        below = region(row(0.2, 3.0e4, :below), wall(0.2, 2.0e4, :below),
                       row(0.3, 3.0e4, :below), wall(0.3, NaN, :nowhere))
        @test isequal(below.low, [-Inf, NaN]) && isequal(below.high, [20.0, NaN])
        @test below.known
        above = region(row(0.2, 3.0e4, :above), wall(0.2, 2.0e4, :above),
                       row(0.3, 1.5e4, :above), wall(0.3, 2.0e4, :above))
        @test above.low == [30.0, 20.0] && above.high == [Inf, Inf]
    end

    @testset "what was not solved is not clear" begin
        at(rows...) = region(rows..., row(0.9, 2.0e4, :below))
        unsolved = at(row(0.2, 2.0e4, :below), wall(0.2, NaN, :unsolved; from=NaN, to=NaN))
        @test isnan(first(unsolved.high)) && !unsolved.known
        @test isnan(first(at(row(0.2, 2.0e4, :mixed)).high))
        # Safe as far as it was solved, which is not the end of the sweep.
        short = at(row(0.2, 3.5e4, :below), wall(0.2, NaN, :everywhere; to=3.0e4))
        @test first(short.high) == 30.0 && !short.known
        # Past a limit that is met, the others do not matter.
        @test at(row(0.2, 2.0e4, :below), wall(0.2, NaN, :everywhere; to=3.0e4)).known
        # The lowest powers have no result.
        late = at(row(0.2, 3.5e4, :below; from=3.0e4))
        @test late.low == [30.0, 10.0] && !late.known
    end

    @testset "binding keeps the range every quantity was solved over" begin
        bound = only(table(binding(answer(row(0.2, 3.5e4, :below),
                                          wall(0.2, NaN, :everywhere; to=2.0e4)))))
        @test (bound.value, bound.to) == (3.5e4, 2.0e4)
    end

    @testset "the edge of the shading does not move when the axis is zoomed" begin
        ax = Makie.Axis(Makie.Figure()[1, 1]; limits=(nothing, (25, 35)))
        drawn = Makie.plot!(ax, answer(row(0.2, 1.2e4, :below), row(0.3, 3.8e4, :below)))
        shade!(ax, drawn)
        band = only(filter(p -> p isa Makie.Band, ax.scene.plots))
        @test last.(band[1][]) ≈ [12, 38]
    end

    @testset "an interval beside a value with nothing safe is shaded whole" begin
        ax = Makie.Axis(Makie.Figure()[1, 1])
        shade!(ax, Makie.plot!(ax, answer(row(0.2, NaN, :nowhere), row(0.3, 3.8e4, :below))))
        box = only(filter(p -> p isa Makie.Poly, ax.scene.plots))[1][]
        @test Makie.widths(box)[1] ≈ 0.1
        @test count_of(Makie.Band, ax) == 0
    end

    @testset "shading asks for one unsafe side and a limit" begin
        @test_throws "opposite sides" region(row(0.2, 2.0e4, :above), row(0.3, 2.0e4, :below))
        @test_throws "at least two values" region(row(0.2, 2.0e4, :below))
        target = draw(answer(row(0.2, 2.0e4, :below; target=30.0),
                             row(0.3, 2.0e4, :below; target=30.0)))
        shade!(Makie.Axis(Makie.Figure()[1, 1]), target)
        @test legend_texts(target) == ["past the target"]
    end

    @testset "$safe is marked as $text" for (safe, beyond, text) in (
        (:everywhere, :above, "limit met above\nthe solved range"),
        (:everywhere, :none, "safe at every\nsolved value"),
        (:nowhere, :none, "unsafe at every\nsolved value"),
        (:unknown, :none, "target not met"),
    )
        drawn = draw(answer(row(0.2, NaN, safe; beyond), row(0.3, NaN, :unsolved)))
        unmet!(Makie.Axis(Makie.Figure()[1, 1]), drawn)
        @test legend_texts(drawn) == [text]
    end

    @testset "a limit met more than once is marked at each place and not joined" begin
        mixed = row(0.2, 1.5e4, :mixed; crossings=[1.5e4, 2.5e4, 3.5e4])
        drawn = draw(answer(mixed, row(0.3, 2.0e4, :below)))
        @test isequal(only(drawn.lines).y, [NaN, 20.0])
        ax = Makie.Axis(Makie.Figure()[1, 1])
        unmet!(ax, drawn)
        @test last.(only(ax.scene.plots)[1][]) ≈ [15, 25, 35]
    end

    @testset "a line crosses a case with no result dotted, or not at all" begin
        only_some(sol) = sol.ps[POWER] == 3.0e4 ? "left out" : nothing
        study = sweep(PLATE, Pair[], POWER => [1.0e4, 2.0e4, 3.0e4, 4.0e4], FLOW => [0.2, 0.3];
                      output=rise, check=sol -> sol.ps[FLOW] == 0.2 ? only_some(sol) : nothing)
        slow, fast = draw(collapse(study, :rise => maximum; versus=POWER)).lines
        @test isnan.(slow.y) == [false, false, true, false]
        @test !any(isnan, fast.y)

        # The only line of two points is the bridge from 20 to 40 kW.
        curve = collapse(study, :rise => maximum; versus=POWER)
        bridges(; kwargs...) = filter(p -> p isa Makie.Lines && length(p[1][]) == 2,
                                      axis_of(Makie.plot(curve; kwargs...)).scene.plots)
        @test first.(only(bridges())[1][]) ≈ [2.0e4, 4.0e4]
        @test isempty(bridges(; bridge=false))

        # As if 30 kW had not been swept: one line through the three solved points.
        through = draw(curve; bridge=(; plain=true))
        @test first(through.lines).x ≈ [1.0e4, 2.0e4, 4.0e4]
        @test !any(isnan, first(through.lines).y)
        @test legend_texts(through) == ["0.2", "0.3"]
    end

    @testset "a line is not carried on past its last solved case" begin
        curve = collapse(DRY, :rise; versus=POWER)
        drawn = draw(curve)
        @test any(l -> isnan(last(l.y)), drawn.lines)
        @test isempty(legend_texts(drawn)[3:end])
    end

    @testset "a limit that is met across a failed case has an open mark" begin
        study = sweep(PLATE, Pair[], POWER => [1.0e4, 2.0e4, 4.0e4, 6.0e4], FLOW => [0.3];
                      output=rise, limits=:rise => at_most(20.0),
                      check=sol -> sol.ps[POWER] == 2.0e4 ? "left out" : nothing)
        ax = Makie.Axis(Makie.Figure()[1, 1])
        crossings!(ax, Makie.plot!(ax, collapse(study, :rise; versus=POWER)))
        mark = last(filter(p -> p isa Makie.Scatter, ax.scene.plots))
        @test mark.color[] in (:white, Makie.to_color(:white))
    end

    @testset "a value with no result at all keeps its panel" begin
        study = sweep(PLATE, Pair[], POWER => [1.0e4, 2.0e4], FLOW => [0.2, 0.3]; output=rise,
                      check=sol -> sol.ps[FLOW] == 0.2 ? "left out" : nothing)
        fig = Makie.plot(collapse(study, :rise => maximum; versus=POWER); col=FLOW)
        @test count(b -> b isa Makie.Axis, fig.content) == 2
    end

    @testset "more values than line styles is an error" begin
        many = sweep(PLATE, Pair[], POWER => [1.0e4], FLOW => 0.2:0.02:0.3; output=rise)
        curves = collapse(many, :rise => maximum; versus=POWER)
        @test_throws "pump_ṁ0 has 6 values" draw(curves; linestyle=FLOW)
        @test length(draw(curves).lines) == 6
    end

    @testset "a limit and a level print as they were given" begin
        label = Label("Power", "kW", 1e-3)
        @test Studies._in_unit(label, 10001.5; given=true) == "10.0015 kW"
        @test Studies._in_unit(Label("Gap", "mm", 1e3), 0.0024; given=true) == "2.4 mm"
    end

    @testset "the answer of binding is one line that names what binds" begin
        drawn = draw(binding(allowed))
        @test length(drawn.lines) == 1
        @test legend_texts(drawn) == unique(Dict(:rise => "Coolant rise", :wall => "wall")[
            r.quantity] for r in table(binding(allowed)))
    end

    """
        map_of(z; limit) -> Collapsed

    A map of the matrix `z` on a grid of whole numbers, with `NaN` for a case with no result.
    """
    function map_of(z; limit=at_most(1.5))
        none = fill(nothing, size(z))
        study = Sweep(nothing, Any[:a, :b], [collect(1.0:size(z, 1)), collect(1.0:size(z, 2))],
                      none, none, false, Pair[:z => limit], Pair[])
        rows = NamedTuple[(; a=float(I[1]), b=float(I[2]), quantity=:z, value=z[I])
                          for I in CartesianIndices(z) if !isnan(z[I])]
        return Collapsed(study, rows, Any[:z], Any[maximum], Any[nothing], Any[:a, :b], Pair[],
                         NamedTuple[], :nominal, 1.0)
    end
    cross((p, q)) = p[1] * q[2] - q[1] * p[2]
    area(points) = abs(sum(cross, zip(points, circshift(points, -1)))) / 2
    area(p::Makie.Polygon) = area(p.exterior) - sum(area, p.interiors; init=0.0)
    function shaded(z; limit=at_most(1.5))
        ax = Makie.Axis(Makie.Figure()[1, 1])
        shade!(ax, Makie.plot!(ax, map_of(z; limit)))
        return sum(area, last(ax.scene.plots)[1][])
    end

    @testset "the shaded part of a map is where the limit is passed" begin
        # An unsafe ring around a safe middle, on a 6 by 5 grid with one corner missing.
        z = [max(abs(i - 3), abs(j - 3)) for i in 1.0:6, j in 1.0:5]
        z[6, 5] = NaN
        # 19 cells have a result, and the safe middle is 3 by 3 with its corners cut off.
        @test shaded(z) ≈ 19 - 8.5
        @test shaded([0.0 0.0; 1.0 1.0; Inf Inf]) > 0.8
        ax = Makie.Axis(Makie.Figure()[1, 1])
        drawn = Makie.plot!(ax, map_of(z))
        holes!(ax, drawn; marker=:xcross)
        blank = first(filter(p -> p isa Makie.Poly, ax.scene.plots))[1][]
        @test length(blank) == 1
        @test legend_texts(drawn) == ["no result"]
    end

    @testset "the highest values of a map are drawn" begin
        polygons(z) = first(draw(map_of(z)).body.plots)[1][]
        filled(z) = sum(area, polygons(z))
        @test filled([1.0 1.0; 2.0 2.0; 2.0 2.0]) ≈ 2
        @test filled(fill(3.0, 2, 2)) ≈ 1
    end

    @testset "a map whose limit has no contour says so" for (limit, text) in (
        (at_most(5.0), "z = 5, met everywhere"), (at_most(0.5), "z = 0.5, met nowhere"))
        drawn = draw(map_of([1.0 1.0; 2.0 2.0]; limit))
        limit!(Makie.Axis(Makie.Figure()[1, 1]), drawn)
        @test legend_texts(drawn) == [text]
    end

    @testset "a field outlines the cells past its limit" begin
        square(i, j) = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]
        @test Set(FIGURES._boundary([square(0, 0)])) == Set(square(0, 0))
        # Two cells side by side lose the edge they share.
        @test length(FIGURES._boundary([square(0, 0), square(1, 0)])) == 2 * 6
    end
end
