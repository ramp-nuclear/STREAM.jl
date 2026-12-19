using Test
using ModelingToolkit
using ModelingToolkit: t_nounits as t, D_nounits as D
using STREAM
using STREAM.Assemblies
using STREAM.Components
using STREAM.Components: Channel  # explicit: Base.Channel also exists
using STREAM.Studies
using STREAM.Thresholds
using STREAM.UQ: Uncertainty
using OrdinaryDiffEq, SteadyStateDiffEq

@isdefined(build_loop) || include("fixtures.jl")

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

const LOOP = plate_loop()
const POWER, FLOW = LOOP.cell.fuel.power, LOOP.pump.ṁ0
const WALL = LOOP.cell.ch.T_wall_left
const GAP = only(filter(p -> string(p) == "gap", parameters(LOOP)))

# The steady coolant rise is Q/(ṁ cp), so the rise over the channel is close to linear in the
# power and gives the answers below a value to be checked against.
rise(sol) = (; rise=sol[LOOP.cell.ch.T_out] - 40.0, wall=sol[WALL])

# Four powers by two flows, every case solved.
const STUDY = sweep(LOOP, Pair[], POWER => [1.0e4, 2.0e4, 3.0e4, 4.0e4], FLOW => [0.2, 0.3];
                    output=rise, limits=[:rise => at_most(20.0), :wall => at_most(90.0),
                                         LOOP.cell.fuel.T => at_most(60.0)],
                    labels=[POWER => Label("Power", "kW", 1e-3), FLOW => Label("Flow", "kg/s"),
                            :rise => Label("Coolant rise", "K")])

# The case at 30 kW and 0.2 kg/s, solved on its own.
const ALONE = solve_steady(LOOP, [POWER => 3.0e4, FLOW => 0.2])

# The same case as a sweep with nothing swept.
const ONE = sweep(LOOP, [POWER => 3.0e4, FLOW => 0.2]; output=rise, limits=STUDY.limits,
                  labels=STUDY.labels)

# The case at 40 kW and 0.1 kg/s is turned down by its check.
const HOT = sweep(LOOP, Pair[], POWER => [1.0e4, 4.0e4], FLOW => [0.1, 0.3];
                  check=sol -> sol[LOOP.cell.ch.T_out] > 100 ? "too hot" : nothing)

# No case converges in one iteration.
const STOPPED = sweep(LOOP, Pair[], POWER => [1.0e4, 4.0e4]; maxiters=1)

# The gap, a design knob, given out of order.
const GAPS = sweep(LOOP, Pair[], GAP => [0.0028, 0.0020])

# The case at 20 kW is left out, between two that are solved.
const SKIPPED = sweep(LOOP, Pair[], POWER => [1.0e4, 2.0e4, 3.0e4], FLOW => [0.3];
                      output=rise, limits=[:rise => at_most(15.0)],
                      check=sol -> sol.ps[POWER] ≈ 2.0e4 ? "left out" : nothing)

# Every output carries the power's 10% systematic uncertainty.
const BANDED = sweep(LOOP, Pair[], POWER => [1.0e4, 2.0e4, 3.0e4], FLOW => [0.3];
                     output=rise, limits=STUDY.limits,
                     uncertainties=[POWER => Uncertainty(; systematic_relative=0.1)])

# The power at which the coolant rise meets its limit, at each flow.
const RISE_LIMITED = table(required(STUDY, :rise; solve_for=POWER, versus=FLOW))

# The rise at the outlet, as a result with a label of its own.
const OUTLET = :rise => last => Label("Outlet rise", "K")

# A plate at power whose rods drop at 2.1 s, saved every half second to 5 s.
const TRIP = StateMachine((:NORMAL => :SCRAM, (m, sys, t) -> t - 2.1, "2.1 s"))
const REACTOR, COLD = build_loop_pk(ReactivityController(
    (state, _, _) -> state === :SCRAM ? -0.05 : 0.0; machine=TRIP))
const AT_POWER = solve_steady(REACTOR, COLD; solver=DynamicSS(Rodas5P()))
const FACE, MESH = REACTOR.rods.cac.T_wall_left, REACTOR.rods.fuel.T

"""
    scram(callbacks...; times=0.0:0.5:5.0) -> ODESolution

The run of the plate from power through its trip, with any other `callbacks`.
"""
function scram(callbacks...; times=0.0:0.5:5.0)
    Components.reset!(TRIP)
    return solve_transient(REACTOR, AT_POWER, times;
                           callbacks=CallbackSet(machine_callbacks(REACTOR, TRIP), callbacks...))
end

const SCRAM = scram()

# A level that rises by 1 each second from 0, until an event at 2.5 s sets it to 0 and moves a
# switch from 1 to 11. Saved each second to 4 s.
@variables level(t) switched(t)
@discretes switch(t)
@mtkcompile tank = System(
    [D(level) ~ 1, switched ~ switch * level], t, [level, switched], [switch];
    discrete_events=[ModelingToolkit.SymbolicDiscreteCallback(
        [2.5] => [level ~ 0.0, switch ~ Pre(switch) + 10]; discrete_parameters=[switch])])
const EMPTIED = solve_transient(tank, [level => 0.0, switch => 1.0], 0.0:1.0:4.0)

# The run stopped at 3 s.
const CUT = scram(DiscreteCallback((u, t, integrator) -> t == 3.0, terminate!))

"""
    required_along(y; limit=at_least(1.0)) -> NamedTuple

The row `required` gives for a quantity that takes the values `y` at `p = 1, 2, ...`.
"""
function required_along(y; limit=at_least(1.0))
    study = given_sweep(p -> (; y=y[round(Int, p)]), :p => eachindex(y);
                        limits=[:y => limit])
    return only(table(required(study, :y; solve_for=:p)))
end

"""
    binding_of(a, b, limits...) -> NamedTuple

The row `binding` keeps of the quantities `:a` and `:b`, which take the values `a` and `b` at
`p = 1, 2, ...`.
"""
function binding_of(a, b, limits...)
    study = given_sweep(p -> (; a=a[round(Int, p)], b=b[round(Int, p)]), :p => eachindex(a);
                        limits=[limits...])
    return only(table(binding(required(study, :a, :b; solve_for=:p))))
end

# Sweeping.

@testset "a sweep solves every combination of its values" begin
    @test size(STUDY.solutions) == (4, 2)
    @test isempty(holes(STUDY))
end

@testset "a sweep sorts the values it is given" begin
    @test GAPS.levels == [[0.0020, 0.0028]]
end

@testset "a sweep with nothing swept is the one case its operating point gives" begin
    @test length(ONE.solutions) == 1
    @test [r.value for r in table(profile(ONE, WALL))] ≈ ALONE[WALL] rtol = 1e-8
end

@testset "a sweep with nothing swept prints as one case" begin
    @test startswith(sprint(show, MIME"text/plain"(), ONE),
                     "Sweep of 1 case, 0 with no result")
end

@testset "a design knob is swept like a parameter" begin
    v = [r.value for r in table(collapse(GAPS, LOOP.cell.ch.v => maximum; versus=GAP))]
    @test v[1] / v[2] ≈ 0.0028 / 0.0020 rtol = 5e-3
end

@testset "a case its check turns down is a hole with the check's reason" begin
    @test holes(HOT) == [(; cell_fuel_power=4.0e4, pump_ṁ0=0.1, reason="too hot")]
end

@testset "printing a sweep gives the reason of each hole" begin
    @test occursin("too hot", sprint(show, MIME"text/plain"(), HOT))
end

@testset "a case whose solve does not converge is a hole" begin
    @test all(h -> occursin("MaxIters", h.reason), holes(STOPPED))
end

@testset "a case whose output throws is a hole with the error's message" begin
    picky(sol) = sol.ps[POWER] > 2.0e4 ? error("no margin") : (; a=1.0)
    @test only(holes(sweep(LOOP, Pair[], POWER => [1.0e4, 4.0e4]; output=picky))).reason ==
          "no margin"
end

@testset "an error in every case is thrown" begin
    cold(sol) = sol.ps[POWER] < 2.0e4 ? "too cold" : nothing
    @test_throws "always" sweep(LOOP, Pair[], POWER => [1.0e4, 4.0e4]; check=cold,
                                output=_ -> error("always"))
end

# Mistakes in a call.

@testset "$what is an error that says so" for (what, message, call) in (
    ("a quantity asked for twice", "twice",
     () -> collapse(STUDY, :rise => minimum, :rise => maximum; versus=POWER)),
    ("a parameter with no values", "no values",
     () -> sweep(LOOP, Pair[], POWER => Float64[])),
    ("an uncertainty at a time other than 0", "t = 0",
     () -> sweep(LOOP, Pair[], POWER => [1.0e4]; output=rise, t=3.0,
                 uncertainties=[POWER => Uncertainty(; systematic_relative=0.1)])),
    ("versus a parameter not swept", "not swept",
     () -> collapse(STUDY, :rise; versus=LOOP.cell.ch.T_in)),
    ("versus a parameter of a sweep with nothing swept", "nothing is swept",
     () -> collapse(ONE, :rise; versus=POWER)),
    ("a value that was not solved", "its values are",
     () -> profile(STUDY, WALL; at=[FLOW => 0.25])),
    ("an output the sweep has not", "no output", () -> profile(STUDY, :osv)),
    ("an output of a solution", "no output", () -> profile(ALONE, :rise)),
    ("collapsing a solution", "needs a swept parameter",
     () -> collapse(ALONE, WALL => maximum; versus=POWER)),
    ("requiring of a solution", "needs a swept parameter",
     () -> required(ALONE, WALL => maximum; solve_for=POWER, equals=90.0)),
    ("requiring of a transient with no value to meet", "pass equals",
     () -> required(SCRAM, FACE => maximum; solve_for=:time)),
    ("a time of a transient that was not saved", "its values are",
     () -> profile(SCRAM, FACE; at=:time => 0.1)),
    ("at no value of a parameter", "at names no value of cell.fuel.power",
     () -> profile(STUDY, :wall; at=POWER => Float64[])),
    ("at one parameter given twice", "at names a parameter twice",
     () -> profile(STUDY, :wall; at=[POWER => 1.0e4, POWER => 2.0e4])),
    ("over one parameter given twice", "over names a parameter twice",
     () -> profile(STUDY, :wall; over=[FLOW => maximum, FLOW => minimum])),
    ("versus a parameter the answer is taken over",
     "taken over Flow, so it cannot also be versus or solve_for",
     () -> collapse(STUDY, :rise; versus=FLOW, over=FLOW => maximum)),
    ("for a parameter the answer is taken over",
     "taken over Time, so it cannot also be versus or solve_for",
     () -> required(SCRAM, FACE => maximum; solve_for=:time, equals=90.0,
                    over=:time => maximum)),
    ("a run solved with save_idxs", "solve it without",
     () -> profile(solve_transient(REACTOR, AT_POWER, 0.0:1.0; save_idxs=[MESH[1, 1]]), FACE)),
    ("a limit's reducer over time for a quantity with no limit", "write time => minimum",
     () -> profile(SCRAM, FACE; over=:time)),
    ("sweeping a variable", "is not a parameter",
     () -> sweep(LOOP, Pair[], LOOP.cell.ch.T_out => [1.0])),
)
    @test_throws message call()
end

# The answers of profile, collapse and field.

@testset "a profile holds the case's own solution, cell by cell" begin
    rows = table(profile(STUDY, WALL, :wall; at=[POWER => 3.0e4, FLOW => 0.2]))
    @test length(rows) == 8
    @test [r.value for r in rows] ≈ [ALONE[WALL]; ALONE[WALL]] rtol = 1e-8
end

@testset "an answer at several values of a parameter holds those cases" begin
    rows = table(collapse(STUDY, :rise; versus=POWER, at=[POWER => [4.0e4, 1.0e4], FLOW => 0.2]))
    @test [r.cell_fuel_power for r in rows] == [1.0e4, 4.0e4]
end

@testset "printing an answer at several values of a parameter lists them" begin
    answer = profile(STUDY, :wall; at=POWER => [1.0e4, 4.0e4])
    @test occursin("at Power = 10 kW, 40 kW:", sprint(show, MIME"text/plain"(), answer))
end

@testset "a profile numbers its cells when no positions are given" begin
    rows = table(profile(STUDY, WALL; at=[POWER => 3.0e4, FLOW => 0.2]))
    @test [r.along for r in rows] == 1:4
end

@testset "a profile of a solution holds its values, cell by cell" begin
    @test [r.value for r in table(profile(ALONE, WALL))] == ALONE[WALL]
end

@testset "a row of a solution's profile carries no parameter values" begin
    @test !haskey(first(table(profile(ALONE, WALL))), :cell_fuel_power)
end

@testset "a row of an answer carries its case's parameter values" begin
    rows = table(profile(STUDY, WALL; at=[POWER => 3.0e4, FLOW => 0.2]))
    @test all(r -> (r.cell_fuel_power, r.pump_ṁ0) == (3.0e4, 0.2), rows)
end

@testset "elements of one variable are told apart" begin
    rows = table(collapse(STUDY, WALL[1] => identity, WALL[4] => identity; versus=POWER))
    @test [r.quantity for r in rows[1:2]] ==
          [Symbol("cell_ch_T_wall_left[1]"), Symbol("cell_ch_T_wall_left[4]")]
    @test rows[1].value < rows[2].value
end

@testset "an answer leaves a hole out of its rows" begin
    @test length(table(collapse(HOT, WALL => maximum; versus=POWER))) == 3
end

@testset "an answer lists a hole as missed" begin
    @test only(collapse(HOT, WALL => maximum; versus=POWER).missed).pump_ṁ0 == 0.1
end

@testset "an answer of a sweep with no case solved has no rows" begin
    @test isempty(table(profile(STOPPED, WALL)))
end

@testset "a quantity alone is reduced to the value nearest its limit" begin
    given = table(collapse(STUDY, WALL => maximum; versus=POWER))
    from_limit = table(collapse(STUDY, :wall; versus=POWER))
    @test [r.value for r in given] ≈ [r.value for r in from_limit]
end

@testset "collapse applies the reducer it is given to each case" begin
    hottest = table(collapse(STUDY, :wall => argmax; versus=POWER))
    @test [r.value for r in hottest] == fill(4, 8)
end

@testset "$what a quantity with neither a reducer nor a limit is an error" for
    (what, call) in (
    ("collapsing", () -> collapse(STUDY, WALL; versus=POWER)),
    ("requiring", () -> required(STUDY, WALL; solve_for=POWER, versus=FLOW)),
    ("requiring a value of", () -> required(STUDY, WALL; equals=90.0, solve_for=POWER)),
)
    @test_throws ArgumentError call()
end

@testset "field gives the solid's value in each cell" begin
    rows = table(field(STUDY, LOOP.cell.fuel; at=[POWER => 2.0e4, FLOW => 0.3]))
    @test [r.value for r in rows] == vec(solve_steady(LOOP, [POWER => 2.0e4, FLOW => 0.3])[
        LOOP.cell.fuel.T])
end

@testset "field of a solution gives the solid's value in each cell" begin
    rows = table(field(ALONE, LOOP.cell.fuel))
    @test [r.value for r in rows] == vec(ALONE[LOOP.cell.fuel.T])
end

@testset "field places each value at the center of its cell" begin
    rows = table(field(STUDY, LOOP.cell.fuel; at=[POWER => 2.0e4, FLOW => 0.3]))
    @test [r.x for r in rows] ≈ repeat([0.25, 0.75] .* 0.00127; inner=4)
    @test [r.z for r in rows] ≈ repeat([0.075, 0.225, 0.375, 0.525], 2)
end

@testset "field outlines each cell by its corners" begin
    answer = field(STUDY, LOOP.cell.fuel; at=[POWER => 2.0e4, FLOW => 0.3])
    @test first(answer.outlines) == [(0.0, 0.0), (0.000635, 0.0), (0.000635, 0.15), (0.0, 0.15)]
end

@testset "a field of more than one case is an error" begin
    @test_throws ArgumentError field(STUDY, LOOP.cell.fuel; at=[POWER => 2.0e4])
end

# A transient solution.

@testset "a transient's case at a saved time holds the values saved then" begin
    rows = table(profile(SCRAM, FACE; at=:time => 1.5))
    @test [r.value for r in rows] == SCRAM[FACE, findfirst(==(1.5), SCRAM.t)]
end

@testset "a transient's case at the time of an event holds the values after it" begin
    kicked = scram(DiscreteCallback((u, t, integrator) -> t == 1.5,
                                    integrator -> integrator[MESH[1, 1]] += 5.0))
    before = SCRAM[MESH[1, 1], findfirst(==(1.5), SCRAM.t)]
    after = first(table(field(kicked, REACTOR.rods.fuel; at=:time => 1.5)))
    @test after.value ≈ before + 5.0 rtol = 1e-6
end

@testset "a transient has a case for each state it saved, the one before an event included" begin
    rows = table(collapse(EMPTIED, level => identity; versus=:time))
    @test [r.value for r in rows] == EMPTIED[level]
    @test [r.time for r in rows] == [0.0, 1.0, 2.0, prevfloat(2.5), 2.5, 3.0, 4.0]
end

@testset "a transient's case at an event of a discrete variable holds the values after it" begin
    @test only(table(profile(EMPTIED, level; at=:time => 2.5))).value == 0.0
end

@testset "a transient's case has the values its discrete variables had then" begin
    rows = table(collapse(EMPTIED, switch => identity, switched => identity; versus=:time))
    levels, switches = EMPTIED[level], [1, 1, 1, 1, 11, 11, 11]
    @test [r.value for r in rows if r.quantity === :switch] == switches
    @test [r.value for r in rows if r.quantity === :switched] ≈ switches .* levels
end

@testset "a transient starts from the state after an event at its start" begin
    filled = DiscreteCallback((u, t, integrator) -> false, terminate!;
                              initialize=(_, u, t, integrator) -> integrator[level] = 5.0)
    run = solve_transient(tank, [level => 0.0, switch => 1.0], 0.0:1.0; callbacks=filled)
    rows = table(collapse(run, level => identity; versus=:time))
    @test [r.value for r in rows] ≈ [5.0, 6.0]
end

@testset "the end of a run that stopped early is a case with no result" begin
    @test collapse(CUT, FACE => maximum; versus=:time).missed == [(; time=5.0)]
end

@testset "a case past where a run stopped says when and why it stopped" begin
    @test_throws "nothing was saved past 3 s, and the run returned Terminated" field(
        CUT, REACTOR.rods.fuel; at=:time => 5.0)
end

@testset "an answer about a transient does not change when its state machine is reset" begin
    run = scram()
    Components.reset!(TRIP)
    rows = table(collapse(run, REACTOR.pk.reactivity => identity; versus=:time))
    @test [r.value for r in rows] == [r.time < 2.1 ? 0.0 : -0.05 for r in rows]
end

@testset "a function of the solution is given a transient one time at a time" begin
    heat_ratio(sol) = threshold_analysis(sol, REACTOR.rods.cac; chf=chfr(q_CHF_mirshak)).chf
    rows = table(profile(SCRAM, heat_ratio; at=:time => 1.5))
    @test [r.value for r in rows] == heat_ratio(SCRAM)[:, findfirst(==(1.5), SCRAM.t)]
end

@testset "required finds $what" for (what, value, times) in (
    ("the times a transient passes a value, at an event too", 1.5, [1.5, 2.5, 4.0]),
    ("a time between the last one saved before an event and the event", 2.3, [2.3, 2.5]),
    ("no time for a value above the one before an event", 2.6, Float64[]),
)
    met = only(table(required(EMPTIED, level => identity; solve_for=:time, equals=value)))
    @test met.crossings ≈ times
end

@testset "a run that stopped goes on heading to the value it was heading to" begin
    cut = solve_transient(tank, [level => 0.0, switch => 1.0], 0.0:1.0:4.0;
                          callbacks=DiscreteCallback((u, t, _) -> t == 2.0, terminate!))
    met = only(table(required(cut, level => identity; solve_for=:time, equals=3.0)))
    @test met.beyond === :above
end

# Answers taken over a parameter.

# Two cells over a 2 by 3 grid: the first rises with both parameters, the second falls.
const GRID = given_sweep((a, b) -> (; y=[a * b, 10 - a * b]), :a => 1:2, :b => 1:3)

# The same with no result at a = 1 and b = 2.
const PATCHY = given_sweep((a, b) -> (a, b) == (1, 2) ? "left out" : (; y=[a * b, 10 - a * b]),
                           :a => 1:2, :b => 1:3)

@testset "an answer taken over a parameter reduces each cell's values along it: $name" for
    (name, over, values) in (
    ("maximum", :b => maximum, [6.0, 8.0]),
    ("last", :b => last, [6.0, 4.0]),
)
    rows = table(profile(GRID, :y; at=:a => 2, over))
    @test [r.value for r in rows] == values
end

@testset "an answer is taken over several parameters in turn" begin
    rows = table(profile(GRID, :y; over=[:b => maximum, :a => minimum]))
    @test [r.value for r in rows] == [3.0, 8.0]
end

@testset "a collapse taken over a parameter reduces along it before along the cells" begin
    rows = table(collapse(GRID, :y => minimum; versus=:a, over=:b => maximum))
    @test [r.value for r in rows] == [3.0, 6.0]
end

@testset "a case taken over one with no result has none" begin
    answer = collapse(PATCHY, :y => maximum; versus=:a, over=:b => maximum)
    @test answer.missed == [(; a=1.0)]
    @test [r.a for r in table(answer)] == [2.0]
end

@testset "printing $what gives the reason of a case with no result" for (what, answer, reason) in (
    ("a profile", profile(PATCHY, :y), "no result at a = 1, b = 2: left out"),
    ("a curve", collapse(CUT, FACE => maximum; versus=:time),
     "no result at Time = 5 s: nothing was saved past 3 s, and the run returned Terminated"),
    ("a requirement", required(PATCHY, :y => maximum; solve_for=:b, equals=9.5),
     "no result at a = 1, b = 2: left out"),
    ("a curve taken over a parameter",
     collapse(PATCHY, :y => maximum; versus=:a, over=:b => maximum),
     "no result at a = 1: there is none at 1 of the 3 values of b, the first at 2: left out"),
    ("a requirement taken over a parameter",
     required(PATCHY, :y => maximum; solve_for=:a, equals=7.0, over=:b => maximum),
     "no result at a = 1: there is none at 1 of the 3 values of b, the first at 2: left out"),
)
    @test occursin(reason, sprint(show, MIME"text/plain"(), answer))
end

@testset "an answer at the cases that have a result gives no reason" begin
    @test !occursin("no result", sprint(show, MIME"text/plain"(),
                                        profile(PATCHY, :y; at=:a => 2)))
end

@testset "a variable of a steady sweep is taken over a swept parameter, in its order" begin
    rows = table(profile(STUDY, WALL; at=FLOW => 0.2, over=POWER => values -> values[2]))
    @test [r.value for r in rows] == STUDY.solutions[2, 1][WALL]
end

@testset "an answer is taken over the values at selects" begin
    rows = table(profile(EMPTIED, level; at=:time => [0.0, 1.0, 4.0], over=:time => maximum))
    @test only(rows).value == last(EMPTIED[level])
end

@testset "the value required over a parameter is the one its worst value requires" begin
    worst = only(table(required(STUDY, :rise; solve_for=POWER, over=FLOW => maximum)))
    @test worst.value == minimum(r.value for r in RISE_LIMITED)
end

@testset "the band of a quantity taken over a parameter carries its uncertainty" begin
    r = only(table(collapse(BANDED, :rise; versus=FLOW, over=POWER => maximum)))
    @test r.upper / r.nominal ≈ 1.1 rtol = 5e-3
end

@testset "a transient taken over its time has the highest value each cell was saved at" begin
    rows = table(profile(SCRAM, FACE; over=:time => maximum))
    @test [r.value for r in rows] == maximum(stack(SCRAM[FACE]); dims=2)[:]
end

@testset "a run that stopped early has no value over its whole time" begin
    answer = profile(CUT, FACE; over=:time => maximum)
    @test isempty(table(answer))
    @test answer.missed == [(;)]
end

@testset "a field taken over time has the highest value each cell was saved at" begin
    rows = table(field(SCRAM, REACTOR.rods.fuel; over=:time => maximum))
    @test [r.value for r in rows] == maximum(stack(vec.(SCRAM[MESH])); dims=2)[:]
end

@testset "a field over cases in which the solid's dimensions differ is an error" begin
    thickness = only(filter(p -> string(p) == "thickness", parameters(LOOP)))
    thick = sweep(LOOP, Pair[], thickness => [0.00127, 0.0020])
    @test_throws "dimensions change" field(thick, LOOP.cell.fuel; over=thickness => maximum)
end

@testset "a parameter alone in over takes the reducer of each quantity's limit" begin
    study = given_sweep((a, b) -> (; high=a * b, low=a * b), :a => 1:2, :b => 1:3;
                        limits=[:high => at_most(5.0), :low => at_least(2.0)])
    rows = table(collapse(study, :high, :low; versus=:a, over=:b))
    @test [r.value for r in rows] == [3.0, 1.0, 6.0, 2.0]
end

@testset "cases side by side with one reason print as one line" begin
    study = given_sweep((a, b) -> b > a ? "left out" : (; y=b), :a => 1:2, :b => 1:4)
    @test endswith(sprint(show, MIME"text/plain"(), study),
                   "\n  no result at a = 1, b = 2 to 4: left out" *
                   "\n  no result at a = 2, b = 3 to 4: left out")
end

# required, on the plate.

@testset "required finds the value at which the limit is met" begin
    met = [solve_steady(LOOP, [POWER => r.value, FLOW => r.pump_ṁ0]) for r in RISE_LIMITED]
    @test [rise(sol).rise for sol in met] ≈ [20.0, 20.0] rtol = 1e-3
end

@testset "required gives a row for each value of versus" begin
    @test [r.pump_ṁ0 for r in RISE_LIMITED] == [0.2, 0.3]
end

@testset "a row of required has no column for the parameter solved for" begin
    @test !haskey(first(RISE_LIMITED), :cell_fuel_power)
end

@testset "more power is less safe, so the safe side of the power is below" begin
    @test all(r -> r.safe === :below, RISE_LIMITED)
end

@testset "more flow is safer, so the safe side of the flow is above" begin
    flow = table(required(STUDY, :rise; equals=20.0, solve_for=FLOW, versus=POWER))
    @test [r.safe for r in flow] == [:everywhere, :above, :nowhere, :nowhere]
end

@testset "equals replaces the declared limit as the value to meet" begin
    other = table(required(STUDY, :rise; equals=30.0, solve_for=POWER, versus=FLOW))
    @test [r.value for r in other] ≈ [r.value for r in RISE_LIMITED] .* 1.5 rtol = 0.02
end

@testset "at leaves required the values of versus it names" begin
    rows = table(required(STUDY, :rise; solve_for=POWER, versus=FLOW, at=FLOW => [0.3]))
    @test rows == [last(RISE_LIMITED)]
end

@testset "at leaves the curve of required the values of solve_for it names" begin
    met = only(table(required(GRID, :y => first; solve_for=:b, equals=3.0,
                              at=[:a => 1, :b => [1, 2]])))
    @test (met.from, met.to, met.beyond) == (1.0, 2.0, :above)
end

@testset "a curve below a limit it never meets is safe everywhere, heading to it above" begin
    rows = table(required(STUDY, :rise; equals=200.0, solve_for=POWER, versus=FLOW))
    @test all(r -> (r.safe, r.beyond) == (:everywhere, :above) && isnan(r.value), rows)
end

@testset "a curve above a limit it never meets is safe nowhere, heading to it below" begin
    rows = table(required(STUDY, :rise; equals=1.0, solve_for=POWER, versus=FLOW))
    @test all(r -> (r.safe, r.beyond) == (:nowhere, :below), rows)
end

@testset "printing required says where a limit it does not meet lies" begin
    @test occursin("safe throughout; heading to it above", sprint(
        show, MIME"text/plain"(),
        required(STUDY, :rise; equals=200.0, solve_for=POWER, versus=FLOW)))
end

# required, on curves of given values.

@testset "a curve that $what heads to its target $side the solved range" for
    (what, y, side) in (
    ("falls and then rises", [2.0, 1.0, 5.0], :above),
    ("falls and then rises a little", [5.0, 1.0, 1.5], :below),
    ("falls", [3.0, 2.0, 1.0], :below),
)
    @test required_along(y; limit=at_least(6.0)).beyond === side
end

@testset "a curve that $what heads to its target on neither end" for (what, y) in (
    ("is flat", [3.0, 3.0]),
    ("is one point", [3.0]),
)
    @test required_along(y; limit=at_least(6.0)).beyond === :none
end

@testset "$statement" for (statement, y, limit, value, safe) in (
    ("a curve falling through a lower limit is safe below the crossing", [3.0, 0.0, -1.0],
     at_least(1.0), 1.0 + 2 / 3, :below),
    ("a curve falling through an upper limit is safe above the crossing", [3.0, 0.0, -1.0],
     at_most(1.0), 1.0 + 2 / 3, :above),
    ("a curve rising through a lower limit is safe above the crossing", [0.0, 2.0],
     at_least(1.0), 1.5, :above),
    ("a curve safe at both ends and not between is mixed, from its first crossing",
     [2.0, 0.0, 2.0], at_least(1.0), 1.5, :mixed),
    ("a curve that touches its limit from the safe side is safe everywhere", [2.0, 1.0, 2.0],
     at_least(1.0), NaN, :everywhere),
    ("a curve that touches its limit from the unsafe side is safe nowhere", [0.0, 1.0, 0.0],
     at_least(1.0), NaN, :nowhere),
    ("a curve that touches its limit after passing it is safe below the crossing",
     [2.0, 0.0, 1.0, 0.0], at_least(1.0), 1.5, :below),
    ("a curve that runs along its limit is safe to the end of the run", [2.0, 1.0, 1.0, 0.0],
     at_least(1.0), 3.0, :below),
    ("a curve on its limit is safe everywhere", [1.0, 1.0], at_least(1.0), NaN, :everywhere),
)
    row = required_along(y; limit)
    @test isequal((row.value, row.safe), (value, safe))
end

@testset "a curve with no finite value is unsolved" begin
    row = required_along(fill(NaN, 3))
    @test isequal((row.value, row.safe), (NaN, :unsolved))
end

@testset "a crossing read across a value that is not finite says so" begin
    row = required_along([2.0, NaN, 0.0])
    @test (row.value, row.safe, row.across_hole) == (2.0, :below, true)
end

@testset "a value that is not finite inside the solved range is a gap" for y in (
    [2.0, NaN, 0.0], [2.0, NaN, 3.0])
    @test required_along(y).gaps == [2.0]
end

@testset "an infinite value is left out of the curve" begin
    row = required_along([Inf, 0.5, 0.2])
    @test (row.safe, row.beyond, row.from) == (:nowhere, :below, 2.0)
end

@testset "a curve whose first value is not finite is read from its second" begin
    @test required_along([NaN, 2.0, 3.0]).safe === :everywhere
end

@testset "a crossing is read across a hole, between the cases on either side" begin
    @test 1.0e4 < only(table(required(SKIPPED, :rise; solve_for=POWER, versus=FLOW))).value <
          3.0e4
end

@testset "a crossing read across a hole says so" begin
    @test only(table(required(SKIPPED, :rise; solve_for=POWER, versus=FLOW))).across_hole
end

@testset "crossings finds $what" for (what, x, y, target, found) in (
    ("a point on the target", [1.0, 2.0, 3.0], [1.0, 2.0, 3.0], 2.0, [2.0]),
    ("a place between two points", [1.0, 2.0, 3.0], [1.0, 2.0, 3.0], 2.5, [2.5]),
    ("nothing past the last point", [1.0, 2.0], [1.0, 2.0], 3.0, Float64[]),
    ("nothing with no points", Float64[], Float64[], 3.0, Float64[]),
)
    @test crossings(x, y, target) == found
end

# binding.

@testset "binding keeps the lowest value of each case, where the safe side is below" begin
    answer = required(STUDY, :rise, :wall; solve_for=POWER, versus=FLOW)
    rows = table(answer)
    lowest(r) = minimum(q.value for q in rows if q.pump_ṁ0 == r.pump_ṁ0 && !isnan(q.value))
    first_met = table(binding(answer))
    @test length(first_met) == 2
    @test all(r -> r.value == lowest(r), first_met)
end

@testset "binding keeps $what" for (what, limits, quantity) in (
    ("the lowest value, where the safe side is below",
     (:a => at_most(3.5), :b => at_most(2.5)), :b),
    ("the highest value, where the safe side is above",
     (:a => at_least(3.5), :b => at_least(2.5)), :a),
    ("a quantity met over one safe everywhere",
     (:a => at_most(2.5), :b => at_most(10.0)), :a),
    ("a quantity safe nowhere", (:a => at_most(2.5), :b => at_most(0.5)), :b),
)
    @test binding_of(1.0:4.0, 1.0:4.0, limits...).quantity === quantity
end

@testset "binding keeps the first quantity, safe everywhere, where every one is" begin
    row = binding_of(1.0:4.0, 1.0:4.0, :a => at_most(10.0), :b => at_most(10.0))
    @test (row.quantity, row.safe) == (:a, :everywhere)
end

@testset "binding keeps the range every quantity was solved over" begin
    row = binding_of(1.0:4.0, [1.0, 2.0, NaN, NaN], :a => at_most(3.5), :b => at_most(10.0))
    @test (row.value, row.to) == (3.5, 2.0)
end

@testset "binding keeps every value a quantity left out inside that range" begin
    row = binding_of(1.0:4.0, [1.0, NaN, 3.0, 4.0], :a => at_most(3.5), :b => at_most(10.0))
    @test row.gaps == [2.0]
end

@testset "binding refuses $what" for (what, a, limits) in (
    ("quantities safe on opposite sides", 1.0:4.0,
     (:a => at_most(2.5), :b => at_least(2.5))),
    ("a quantity that meets its limit more than once", [3.0, 1.0, 1.0, 3.0],
     (:a => at_most(2.0), :b => at_least(2.5))),
)
    @test_throws ArgumentError binding_of(a, 1.0:4.0, limits...)
end

# Results with a reducer, or a label, of their own.

@testset "a reduced variable meets the value its output's limit sets" begin
    wall = required(STUDY, WALL => maximum; equals=90.0, solve_for=POWER)
    from_output = table(required(STUDY, :wall; solve_for=POWER))
    @test [r.value for r in table(wall)] ≈ [r.value for r in from_output]
end

@testset "binding refuses a quantity with no declared limit" begin
    @test_throws ArgumentError binding(required(STUDY, WALL => maximum; equals=90.0,
                                                solve_for=POWER))
end

@testset "a result with a label of its own needs equals" begin
    @test_throws "pass equals" required(STUDY, OUTLET; solve_for=POWER, versus=FLOW)
end

@testset "a result with a label of its own has no safe side" begin
    asked = required(STUDY, OUTLET; equals=12.0, solve_for=POWER, versus=FLOW)
    @test all(r -> r.safe === :unknown, table(asked))
end

@testset "binding refuses a result with a label of its own" begin
    asked = required(STUDY, OUTLET; equals=12.0, solve_for=POWER, versus=FLOW)
    @test_throws "label of its own" binding(asked)
end

@testset "printing required names a result by its own label" begin
    asked = required(STUDY, OUTLET; equals=12.0, solve_for=POWER, versus=FLOW)
    @test occursin("Outlet rise at", sprint(show, MIME"text/plain"(), asked))
end

# Uncertainty.

@testset "the band of a quantity carries the uncertainty of the power" begin
    r = last(table(collapse(BANDED, :rise; versus=POWER)))
    # The rise is proportional to the power, so it carries the power's 10%.
    @test r.upper / r.nominal ≈ 1.1 rtol = 5e-3
end

@testset "the conservative bound of a quantity safe below its limit is the upper edge" begin
    careful = only(table(required(BANDED, :rise; equals=12.0, solve_for=POWER, versus=FLOW,
                                  bound=:conservative)))
    @test careful.bound === :upper
end

@testset "a conservative bound meets the limit before the nominal curve" begin
    nominal = only(table(required(BANDED, :rise; equals=12.0, solve_for=POWER, versus=FLOW)))
    careful = only(table(required(BANDED, :rise; equals=12.0, solve_for=POWER, versus=FLOW,
                                  bound=:conservative)))
    @test careful.value ≈ nominal.value / 1.1 rtol = 5e-3
end

@testset "a row on a bound keeps the value of the nominal curve" begin
    nominal = only(table(required(BANDED, :rise; equals=12.0, solve_for=POWER, versus=FLOW)))
    careful = only(table(required(BANDED, :rise; equals=12.0, solve_for=POWER, versus=FLOW,
                                  bound=:conservative)))
    @test careful.nominal == nominal.value
end

@testset "a bound on $what is an error" for (what, call) in (
    ("a variable, which carries no uncertainty",
     () -> collapse(BANDED, WALL => maximum; versus=POWER, bound=:upper)),
    ("a sweep with no uncertainties", () -> collapse(STUDY, :rise; versus=POWER,
                                                     bound=:conservative)),
)
    @test_throws ArgumentError call()
end

@testset "a result with a label of its own has no conservative bound in $question" for
    (question, call) in (
    ("collapse", () -> collapse(BANDED, OUTLET; versus=POWER, bound=:conservative)),
    ("required", () -> required(BANDED, OUTLET; equals=12.0, solve_for=POWER,
                                bound=:conservative)),
)
    @test_throws "pass :lower or :upper" call()
end

# Merging.

"""
    along_p(values; y=identity, kwargs...) -> Sweep

A sweep of `:p` over `values`, at `:q = 1`, whose output `y` is `y(p)`, or a `String`, the
reason the case has no result. `kwargs` go to `given_sweep`.
"""
function along_p(values; y=identity, kwargs...)
    outputs(p, _) = y isa String ? y : (; y=y(p))
    return given_sweep(outputs, :p => values, :q => [1.0]; kwargs...)
end

"""
    unlike(study; ssys=study.ssys, banded=study.banded) -> Sweep

`study` with another system, or with uncertainties where it had none.
"""
unlike(s; ssys=s.ssys, banded=s.banded) =
    Studies.Sweep(ssys, s.parameters, s.levels, s.solutions, s.outputs, banded, s.limits,
                  s.labels)

@testset "a merged study has every value either sweep has" begin
    @test merge(along_p([1, 3]), along_p([2, 3, 4])).levels == [[1.0, 2.0, 3.0, 4.0], [1.0]]
end

@testset "a case neither merged sweep has is a hole that says so" begin
    a = given_sweep((p, q) -> (; y=p), :p => [1, 2], :q => [1])
    b = given_sweep((p, q) -> (; y=p), :p => [3], :q => [2])
    @test [(h.p, h.q) for h in holes(merge(a, b))] == [(3.0, 1.0), (1.0, 2.0), (2.0, 2.0)]
    @test all(h -> occursin("neither merged sweep", h.reason), holes(merge(a, b)))
end

@testset "where one merged sweep has a result and the other a hole, the result is kept" for
    (a, b) in ((along_p([1, 2]; y="failed"), along_p([1, 2])),
               (along_p([1, 2]), along_p([1, 2]; y="failed")))
    @test isempty(holes(merge(a, b)))
end

@testset "where both merged sweeps have a result, the second one's is kept" begin
    merged = merge(along_p([1, 2]), along_p([2]; y=p -> 10p))
    @test vec([o.y for o in merged.outputs]) == [1.0, 20.0]
end

@testset "where both merged sweeps have a hole, the second one's reason is kept" begin
    merged = merge(along_p([1]; y="first"), along_p([1]; y="second"))
    @test only(holes(merged)).reason == "second"
end

@testset "a value equal but for rounding is one value of the merged study" begin
    @test merge(along_p([0.3]), along_p([0.1 + 0.2])).levels == [[0.3], [1.0]]
end

@testset "at a value equal but for rounding, the second sweep's case is kept" begin
    merged = merge(along_p([0.3]), along_p([0.1 + 0.2]; y=p -> 10p))
    @test only(merged.outputs).y == 10 * (0.1 + 0.2)
end

@testset "a value equal to zero but for rounding is zero in the merged study" begin
    @test merge(along_p([0.0, 1.0]), along_p([0.1 + 0.2 - 0.3, 2.0])).levels ==
          [[0.0, 1.0, 2.0], [1.0]]
end

@testset "values of one sweep equal but for rounding are one value when merged" begin
    merged = merge(along_p([1.0, 1.0 + 1.0e-12]), along_p([1.0 + 5.0e-13]; y=_ -> 99.0))
    @test [o.y for o in vec(merged.outputs)] == [99.0]
end

@testset "merging three sweeps merges them in turn" begin
    @test merge(along_p([1]), along_p([2]), along_p([3])).levels == [[1.0, 2.0, 3.0], [1.0]]
end

@testset "merging sweeps that differ in their $what is an error that names it" for
    (what, other) in (
    ("parameters swept", given_sweep((p, r) -> (; y=p), :p => [2], :r => [1.0])),
    ("outputs", given_sweep((p, _) -> (; z=p), :p => [2], :q => [1.0])),
    ("limits", along_p([2]; limits=[:y => at_most(1.0)])),
    ("labels", along_p([2]; labels=[:y => Label("Y")])),
    ("uncertainties", unlike(along_p([2]); banded=true)),
)
    @test_throws "sweep 2 differs from the first in its $what" merge(along_p([1]), other)
end

@testset "merging sweeps of two systems is an error that asks for one compiled system" begin
    @test_throws "one compiled system" merge(along_p([1]), unlike(along_p([2]); ssys=:other))
end

@testset "merging three sweeps names the one that differs" begin
    @test_throws "sweep 3 differs from the first in its labels" merge(
        along_p([1]), along_p([2]), along_p([3]; labels=[:y => Label("Y")]))
end

@testset "a limit only the second merged sweep declares is a difference" begin
    once = along_p([1]; limits=[:y => at_most(1.0), :y => at_most(1.0)])
    more = along_p([2]; limits=[:y => at_most(1.0), :z => at_most(2.0)])
    @test_throws "differs from the first in its limits" merge(once, more)
end

@testset "a sweep with no case solved merges with one of any outputs" begin
    @test length(holes(merge(along_p([1]), given_sweep((_, _) -> "failed", :p => [2],
                                                       :q => [1.0])))) == 1
end

@testset "the merged halves of a sweep give the answers of the whole" begin
    half(powers) = sweep(LOOP, Pair[], POWER => powers, FLOW => [0.2, 0.3]; output=rise,
                         limits=STUDY.limits, labels=STUDY.labels)
    merged = merge(half([1.0e4, 2.0e4]), half([3.0e4, 4.0e4]))
    @test table(required(merged, :rise; solve_for=POWER, versus=FLOW)) == RISE_LIMITED
end

@testset "the merged halves of a sweep with uncertainties keep its band" begin
    half(powers) = sweep(LOOP, Pair[], POWER => powers, FLOW => [0.3]; output=rise,
                         limits=STUDY.limits,
                         uncertainties=[POWER => Uncertainty(; systematic_relative=0.1)])
    merged = merge(half([1.0e4]), half([2.0e4, 3.0e4]))
    @test table(profile(merged, :rise)) == table(profile(BANDED, :rise))
end

# Printing.

@testset "a value the user gave prints as given, without the scale's rounding" for
    (label, value, printed) in (
    (Label("Power", "kW", 1e-3), 10001.5, "10.0015 kW"),
    (Label("Gap", "mm", 1e3), 0.0024, "2.4 mm"),
)
    @test Studies._in_unit(label, value; given=true) == printed
end
