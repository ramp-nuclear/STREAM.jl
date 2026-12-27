# Ask a transient the questions of a study

A transient solution contains the results over some time range.
[`collapse`](@ref STREAM.Studies.collapse), [`profile`](@ref STREAM.Studies.profile),
[`field`](@ref STREAM.Studies.field) and [`required`](@ref STREAM.Studies.required) take it as
they take a
[`sweep`](@ref STREAM.Studies.sweep), with `:time` as the parameter. A sweep can also solve a
transient in each of its cases, as [the sections on sweeps](@ref sweep-transients) do. The example
is the plate of
[A parameter study](../tutorials/10_parameter_study.md) with fewer cells, in a loop with a
flywheel. Its reactor trips when the flow falls below 0.4 kg/s, and the shutdown rods start to
move 0.3 s after that signal:

```@example transients
using STREAM
using STREAM.Components: Pump, Inertia, HeatExchanger, HeatDiffusion, Slab, ChannelAndContacts
using STREAM.Components: PointKinetics, ReactivityController, StateMachine, machine_callbacks,
    reset!
using STREAM.Assemblies: inseries, symmetric_plate
using STREAM.Studies: sweep, profile, collapse, field, required, binding, table, at_least,
    at_most, Label
using STREAM.Thresholds
using STREAM.Utilities: cosine_shape
using ModelingToolkit: @named, @parameters, mtkcompile
using OrdinaryDiffEq: Rodas5P
using OrdinaryDiffEqNonlinearSolve: BrownFullBasicInit
using SteadyStateDiffEq: DynamicSS
using CairoMakie

machine = StateMachine(; abort_states=(:COLD,))
rods = ReactivityController(; machine) do state, t_state, t
    state === :NORMAL ? 0.0 : -0.05 * clamp((t - t_state - 0.3) / 0.5, 0.0, 1.0)
end
@named pk = PointKinetics(rods)

@parameters power = 4.0e4
n = 10
z_edges = range(0.0, 0.6; length=n + 1)
plate = Slab(; x=range(0.0, 0.00127; length=5), z=z_edges, y=0.063,
             material=Solid(2700.0, 900.0, 180.0))
@named fuel = HeatDiffusion(plate; power_shape=repeat(cosine_shape(z_edges, 1.4) ./ 4, 1, 4))
@named ch = ChannelAndContacts(; n, geometry=Duct(0.6, Rectangular(0.067, 0.0024); heated=0.063))
@named cell = symmetric_plate(ch, fuel)
@named pump = Pump(2.0e4)
@named flywheel = Inertia(4.0e4)
@named hx = HeatExchanger(40.0)
@named loop = assembly([inseries(pump, flywheel, hx, cell.ch, pump), pump.outlet.p ~ 1.7e5,
                        cell.fuel.power ~ power * pk.P], pump, flywheel, hx, cell, pk)
machine.transitions = [(:NORMAL => :SCRAM, pump.inlet.ṁ < 0.4, "low flow")]
sys = mtkcompile(loop)
channel = sys.cell.ch
wall = channel.T_wall_left
nothing # hide
```

## Solve the transient

The pump loses most of its head at the start. The steady state comes first, then the run from
it, with the machine reset so that it can run again:

```@example transients
steady = solve_steady(sys, [channel.inlet.ṁ => 0.6]; solver=DynamicSS(Rodas5P()))
function trip(times)
    reset!(machine)
    return solve_transient(sys, steady, times; overrides=[sys.pump.dP_pump => 2.0e3],
                           callbacks=machine_callbacks(sys, machine),
                           initializealg=BrownFullBasicInit(; abstol=1e-8))
end
sol = trip(0.0:0.05:5.0)
t_trip = machine.t_state
```

## Show a quantity against time

Each saved state is a case, so `collapse` with `versus=:time` gives a line. An event saves two
states, the one just before it and the one after it. Both are on the line, so a jump is drawn as a
vertical step and the highest value over the run counts the one just before it. `at` the event's
time is the state after it:

```@example transients
plot(collapse(sol, wall => maximum, channel.T => last; versus=:time))
```

A solution carries no limits and no labels, so each line is named by its variable and a quantity
needs a reducer. A [sweep of transients](@ref sweep-transients) has both, with nothing swept too.

## Show a profile at some of the times

`at` takes one saved time, or several:

```@example transients
plot(profile(sol, wall; at=:time => [0.0, 0.5, 1.0, 1.5, 3.0]))
```

Without `at` there is a line for every saved time, too many to read here. `field` shows the plate
at one time:

```@example transients
plot(field(sol, sys.cell.fuel; at=:time => 1.0))
```

## Take the highest value over the run

`over=:time => maximum` gives the highest value each cell reaches, whenever it reaches it:

```@example transients
plot(profile(sol, wall; over=:time => maximum))
```

`field` takes it too. In `collapse` and `required`, `over` goes first and works cell by cell. In
`collapse(study, wall => last; versus=power, over=:time => maximum)`, on a sweep of transients such
as the one below, each cell keeps the highest temperature it reaches during the run, and `last` then
picks the cell at the outlet.

`at` chooses the times `over` looks at, so `at=:time => 0.0:0.05:1.0, over=:time => maximum` is the
highest value in the first second. [Ask your own question of a study](study_questions.md) uses
`over` on a swept parameter the same way.

A reduction sees the saved times and nothing between them. The same run saved once a second,
and at the trip, misses the peak by almost 6 K:

```@example transients
hottest(sol) = maximum(r.value for r in table(profile(sol, wall; over=:time => maximum)))
coarse = trip(0.0:1.0:5.0)
(; fine=hottest(sol), coarse=hottest(coarse))
```

Save often enough that a finer grid no longer changes the answer:

```@example transients
@assert 5 < hottest(sol) - hottest(coarse) < 6 # hide
@assert isapprox(hottest(trip(0.0:0.01:5.0)), hottest(sol); atol=0.2)
```

## Find when a value is reached

`required` solves for the time. A solution has no declared limit, so `equals` names the value:

```@example transients
hot = required(sol, wall => maximum; solve_for=:time, equals=95.0)
```

It prints the first time the wall passes 95 °C, then every crossing: one as it heats and one as
it cools. The table has them as `value` and `crossings`.

## [Sweep a transient](@id sweep-transients)

With `times`, every case of a [`sweep`](@ref STREAM.Studies.sweep) solves its steady state and then
the transient that starts from it. The steady solve takes `solver` as before, the change that
starts the transient goes in `overrides`, and what is left for [`solve_transient`](@ref), such as
its own `solver` and tolerances, goes in `transient`. A machine remembers its trip, so name it in
`machines`, and the sweep resets it before each case:

```@example transients
osv(sol) = threshold_analysis(sol, channel; osv=s -> q_OSV_saha_zuber(s) ./ s.q_flux)
study = sweep(sys, [channel.inlet.ṁ => 0.6], power => (20:10:60) .* 1e3; times=0.0:0.05:3.0,
              overrides=[sys.pump.dP_pump => 2.0e3],
              callbacks=machine_callbacks(sys, machine), machines=[machine],
              solver=DynamicSS(Rodas5P()),
              transient=(; initializealg=BrownFullBasicInit(; abstol=1e-8)),
              output=sol -> (; osv(sol)..., t_trip=machine.t_state),
              limits=[wall => at_most(100.0), :osv => at_least(2.0)],
              labels=[power => Label("Power per plate", "kW", 1e-3),
                      wall => Label("Wall temperature", "°C"), :osv => Label("OSV ratio"),
                      :t_trip => Label("Trip", "s")])
```

Leaving `machine` out is an error here, since the rods follow it. A machine that only a callback
or a function of your own holds cannot be found, and stays tripped from one case to the next.

The study has the swept parameters and then `:time`, and every question takes it as it takes any
parameter:

```@example transients
plot(collapse(study, wall; versus=:time))
```

`output` is given the whole transient. An array in it has time as its last axis, and a number such
as `t_trip` is the same at every time, so `at` any time shows it against the power:

```@example transients
trips = table(collapse(study, :t_trip => identity; versus=power, at=:time => 0.0))
[(; row.power, row.value) for row in trips]
```

`machine.t_state` is the time of the trip only when there was one: it reads 0.0 for a run that
never trips.

!!! warning "The state at a trip is not a point of the study"
    A study of several runs holds one set of `times`, the same for every run. Each run trips at a
    time of its own, where the other runs saved nothing, so the states saved at the trip are left
    out and a peak there can be missed. Make `times` fine enough to see it. `output` is given the
    whole run, those states included, so a peak computed there counts them:
    `output=sol -> (; peak=maximum(maximum, sol[wall]))`.

At one of the `times` that an event falls on, the case is the state after the event. A run that
stops early has no result at the times after it.

With `uncertainties`, as in [Judge a study on its uncertainty](study_uncertainty.md), the outputs
carry a band at every time. Unlike a run without uncertainties, one that fails midway has no
result at any time.

!!! warning "No uncertainty band on a run with callbacks"
    `sweep` refuses `uncertainties` together with `callbacks` or `machines`, so a run that can trip
    has no band. The band is computed from derivatives, and those do not follow a trip whose time
    moves with the inputs. Point kinetics alone is fine, as when the reactivity is a function of
    time. For a run that trips, sample it as
    [Propagate input uncertainties](uncertainty.md) does with
    [`monte_carlo`](@ref STREAM.UQ.monte_carlo).

## Find the power a transient allows

`over=:time`, with no reducer, takes each quantity at its worst for the limit it has: the highest
wall temperature and the lowest OSV ratio. `required` then gives the power at which the worst
moment of the transient meets each limit:

```@example transients
allowed = required(study, wall, :osv; solve_for=power, over=:time)
```

The limit met first is [`binding`](@ref STREAM.Studies.binding) of that:

```@example transients
limiting = binding(allowed)
```

## Read a run that stopped early

A run can stop before its last time, when a state in `abort_states` is entered or when the
solver fails. The times after the stop are then cases with no result. An answer over time
uses the times the run reached, and prints that it stopped and why. Here the run stops when
the last cell of the wall has cooled to 60 °C:

```@example transients
push!(machine, (:SCRAM => :COLD, wall[n] < 60.0, "cooled down"))
stopped = trip(0.0:0.05:5.0)
profile(stopped, wall; over=:time => maximum)
```

Against time, the line ends where the run stopped:

```@example transients
plot(collapse(stopped, wall => maximum; versus=:time))
```

## Check it

The rods wait 0.3 s after the signal while the flow goes on falling, so the wall is hottest after
the trip and not at it:

```@example transients
line = table(collapse(sol, wall => maximum; versus=:time))
t_peak = argmax(r -> r.value, line).time
@assert t_peak > t_trip + 0.2
```

The transient therefore allows less power than the steady state it starts from:

```@example transients
at_start = required(study, wall; solve_for=power, at=:time => 0.0)
@assert only(table(limiting)).value < only(table(at_start)).value - 1.0e4
```

The [Studies reference](../reference/studies.md) lists every question a study answers and every
part of a figure.
