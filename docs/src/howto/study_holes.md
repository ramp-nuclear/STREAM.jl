# Find out why a case has no result

A [`sweep`](@ref STREAM.Studies.sweep) does not stop at a case that fails. The case becomes a
hole, with its reason, and the answers say where they had to leave it out. The examples use the
plate of [A parameter study](../tutorials/10_parameter_study.md) with fewer cells:

```@example holes
using STREAM
using STREAM.Components: Pump, HeatExchanger, HeatDiffusion, Slab, ChannelAndContacts
using STREAM.Assemblies: inseries, symmetric_plate
using STREAM.Thresholds
using STREAM.Studies: sweep, collapse, required, holes, at_least, Label
using STREAM.Utilities: cosine_shape
using DataFrames: DataFrame
using ModelingToolkit: @named, mtkcompile
using CairoMakie

n = 10
z_edges = range(0.0, 0.6; length=n + 1)
plate = Slab(; x=range(0.0, 0.00127; length=5), z=z_edges, y=0.063,
             material=Solid(2700.0, 900.0, 180.0))
@named fuel = HeatDiffusion(plate; power=2.5e4, power_shape=repeat(cosine_shape(z_edges, 1.4) ./ 4, 1, 4))
@named ch = ChannelAndContacts(; n, g=-G_EARTH,
                               geometry=Duct(0.6, Rectangular(0.067, 0.0024); heated=0.063))
@named cell = symmetric_plate(ch, fuel)
@named pump = Pump(; ṁ0=0.4)
@named hx = HeatExchanger(40.0)
@named loop = assembly([inseries(pump, hx, cell.ch, pump), pump.outlet.p ~ 1.7e5],
                       pump, hx, cell)
sys = mtkcompile(loop)
power, flow, channel = sys.cell.fuel.power, sys.pump.ṁ0, sys.cell.ch
nothing # hide
```

## Say what counts as a result

A case is a hole when its solve throws or does not converge, when `output` throws, or when
`check` returns a reason. Use `check` for a state the model solves but does not describe, such
as boiling in a single-phase channel:

```@example holes
boils(sol) = any(sol[channel.T] .>= sol[channel.T_sat]) ? "the coolant boils" : nothing
osv(sol) = threshold_analysis(sol, channel; osv=s -> q_OSV_saha_zuber(s) ./ s.q_flux)
study = sweep(sys, Pair[], power => (10:10:80) .* 1e3, flow => [0.1, 0.2, 0.3, 0.4];
              output=osv, check=boils, limits=:osv => at_least(1.3),
              labels=[power => Label("Power per plate", "kW", 1e-3),
                      flow => Label("Mass flow", "kg/s"), :osv => Label("OSV ratio")])
nothing # hide
```

A solve can also converge to a state with no physical meaning, and only `check` catches that. The
loop in [Ask your own question of a study](study_questions.md) has such a case when it starts
from a poor guess. A check on the range the answer has to lie in turns it into a hole:

```julia
check = sol -> maximum(sol[channel.T_wall_left]) > 300 ? "the wall is too hot" : nothing
```

## List them

[`holes`](@ref STREAM.Studies.holes) gives each one's parameters and its reason:

```@example holes
DataFrame(holes(study))
```

The error of a case that threw is kept in `study.solutions`, at the same place in the grid, in
the hole's `error` field. If every case throws, so does the sweep, since that is a mistake in the
call rather than in a case. To bound a case that does not converge, pass `maxiters` to the
sweep, which hands it to the solver.

## Read an answer that has holes

A line crosses a hole between two solved cases as a dotted straight line, and the legend says so.
It stops at the last solved case: nothing is carried on past it. Leave out one case in the middle
to see both:

```@example holes
skip(sol) = sol.ps[power] == 4.0e4 && sol.ps[flow] == 0.3 ? "left out" : boils(sol)
gappy = sweep(sys, Pair[], power => (10:10:80) .* 1e3, flow => [0.2, 0.3]; output=osv, check=skip,
              limits=study.limits, labels=study.labels)
plot(collapse(gappy, :osv; versus=power))
```

`bridge=false` leaves the dotted part out, and the line breaks there. When the failed case does
not matter, `bridge=(; plain=true)` draws the line straight through it, with no mark and nothing in
the legend. `look!(; bridge=(; plain=true))` does that for every figure.

A map shows the part of the grid beside a hole in grey. `marker` also marks each case:

```@example holes
plot(collapse(study, :osv; versus=(power, flow)); holes=(; marker=:xcross))
```

A quantity that does not pass its limit within the solved cases has no required value.
[`required`](@ref STREAM.Studies.required) then says so, and which way the limit lies:

```@example holes
needed = required(study, :osv; solve_for=flow, versus=power)
```

On the figure an open triangle sits at the end of the solved range and points that way:

```@example holes
plot(needed)
```

At 40 kW the triangle sits above the lowest flow swept, because the coolant boiled at the flow
below it and that case gave no result. In the table, `from` and `to` are the
range that was solved, `gaps` counts the holes inside it, and `across_hole` is true where the
value was read across one.

The [Studies reference](../reference/studies.md) lists every question a study answers and every
part of a figure.
