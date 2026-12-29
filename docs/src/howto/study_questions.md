# Ask your own question of a study

[A parameter study](../tutorials/10_parameter_study.md) sweeps a power and a flow, and judges the
worst cell against a limit. This page sweeps a dimension instead, and asks for the outlet, the
place of the hottest cell, and a temperature that is nobody's limit. The plate is the tutorial's,
with fewer cells, a pump that holds its head, and the channel gap as a *design knob*, explained
in [Scan a design parameter](design_knobs.md):

```@example questions
using STREAM
using STREAM.Components: Pump, HeatExchanger, HeatDiffusion, Slab, ChannelAndContacts
using STREAM.Assemblies: inseries, symmetric_plate
using STREAM.Studies: sweep, profile, collapse, required, table, at_most, Label
using STREAM.Utilities: cosine_shape
using ModelingToolkit: @named, mtkcompile
using CairoMakie

gap = @design_knob gap = 0.0024
n = 10
z_edges = range(0.0, 0.6; length=n + 1)
plate = Slab(; x=range(0.0, 0.00127; length=5), z=z_edges, y=0.063,
             material=Solid(2700.0, 900.0, 180.0))
@named fuel = HeatDiffusion(plate; power=2.5e4, power_shape=repeat(cosine_shape(z_edges, 1.4) ./ 4, 1, 4))
@named ch = ChannelAndContacts(; n, g=-G_EARTH,
                               geometry=Duct(0.6, Rectangular(0.067, gap); heated=0.063))
@named cell = symmetric_plate(ch, fuel)
@named pump = Pump(2.0e4)
@named hx = HeatExchanger(40.0)
@named loop = assembly([inseries(pump, hx, cell.ch, pump), pump.outlet.p ~ 1.7e5],
                       pump, hx, cell)
sys = mtkcompile(loop)
power, channel = sys.cell.fuel.power, sys.cell.ch
wall = channel.T_wall_left
nothing # hide
```

## Sweep a dimension

A knob is swept like any other parameter. The second argument of `sweep` is the operating point
every case starts from, `name => value` pairs as [`solve_steady`](@ref) takes them. Here it holds
one, a flow near what this pump drives:

```@example questions
gaps = gap => [0.0018, 0.0021, 0.0024, 0.0027, 0.0030]
study = sweep(sys, [channel.inlet.ṁ => 0.6], gaps, power => (30:20:110) .* 1e3;
              limits=wall => at_most(125.0),
              labels=[gap => Label("Channel gap", "mm", 1e3),
                      power => Label("Power per plate", "kW", 1e-3),
                      wall => Label("Wall temperature", "°C"),
                      channel.T => Label("Coolant temperature", "°C")])
```

```@example questions
plot(collapse(study, wall; versus=gap))
```

## Give every case a good start

The start matters more here than in the tutorial, where the pump sets the flow. Here the flow is
solved for, and without a start the solve begins from the default 0.1 kg/s. These are the same
gaps without one, at 40 and 80 kW, two powers between those swept above:

```@example questions
between = power => [40e3, 80e3]
cold = sweep(sys, Pair[], gaps, between; limits=study.limits, labels=study.labels)
```

The printed sweep lists a case that did not converge. It does not list the cases where the
solver reports success for a state that means nothing. A plot of the worst cell shows those:

```@example questions
worst = table(collapse(cold, wall; versus=gap)) # hide
@assert any(r -> r.gap ≈ 0.0024 && 1500 < r.value < 2500, worst) # hide
@assert all(r -> r.value < 500, filter(r -> !(r.gap ≈ 0.0024), worst)) # hide
plot(collapse(cold, wall; versus=gap))
```

At 2.4 mm a hottest wall is at 2000 °C, far from the gaps on either side. The equations
balance there, but the correlations mean nothing at such a temperature. Which cases end in
such a state depends on the path the solver takes, and can change with the version of Julia.
So plot the worst cell first, and look for a point that does not belong with its neighbours.
Started from 0.6 kg/s, all ten cases have a result, and no wall passes its limit:

```@example questions
warm = sweep(sys, [channel.inlet.ṁ => 0.6], gaps, between; limits=study.limits,
             labels=study.labels)
plot(collapse(warm, wall; versus=gap))
```

The cases the poor start got right need not be solved again. A second sweep over only the gaps
that went wrong, from the better start, mends the first one: `merge` makes one study of the two,
and where both have a result it keeps the second one's. The sweep you trust goes second:

```@example questions
redone = sweep(sys, [channel.inlet.ṁ => 0.6], gap => [0.0024, 0.0030], between;
               limits=study.limits, labels=study.labels)
mended = merge(cold, redone)
worst_mended = [r.value for r in table(collapse(mended, wall; versus=gap))] # hide
@assert worst_mended ≈ [r.value for r in table(collapse(warm, wall; versus=gap))] # hide
plot(collapse(mended, wall; versus=gap))
```

Two sweeps over different ranges merge the same way, each from the start that suits it. Both
have to ask the same question: the same parameters, outputs, limits and labels, which `merge`
checks, and the same `check` and `uncertainties`. A combination of values neither sweep has is
a case with no result, as [Find out why a case has no result](study_holes.md) describes.

When no start suits every case, `solver=DynamicSS(Rodas5P())` integrates each one to its steady
state, as [Get a steady solve to converge](steady_solve.md) describes. `sweep` hands it, and any
other keyword it does not know, to [`solve_steady`](@ref).

## Reduce a case your own way

A quantity with a limit is reduced to its worst cell. Write `quantity => reducer` for anything
else. The reducer is a function of the values along the channel, so `last` is the outlet:

```@example questions
plot(collapse(study, channel.T => last; versus=gap))
```

`argmax` gives the number of the hottest cell rather than a temperature, so it takes a label of
its own. Not every answer needs a figure, and [`table`](@ref STREAM.UQ.table) gives its numbers:

```@example questions
hottest = collapse(study, wall => argmax => Label("Hottest cell"); versus=gap, at=power => 1.1e5)
[(; row.gap, row.value) for row in table(hottest)]
```

A function of the solution works where a variable does. Here, the largest difference between the
wall and the coolant beside it:

```@example questions
superheat(sol) = sol[wall] .- sol[channel.T]
plot(collapse(study, superheat => maximum => Label("Wall above coolant", "K"); versus=gap))
```

## Take the worst over a parameter

Asked against the power, the wall temperature has a line for each of the five gaps. Suppose the
gap as built may be any of the five, and you want one line: how hot the wall can get at each power,
whichever gap it turns out to be. `over=gap => maximum` gives that line:

```@example questions
plot(collapse(study, wall; versus=power, over=gap => maximum))
```

Each point of the line is found in two steps. First `over` goes through the wall cell by cell, and
keeps the highest of the five temperatures the cell has, one for each gap. That leaves one
temperature for each of the ten cells, and `collapse` then takes the hottest cell, as it did without
`over`.

The function after `gap =>` is your choice. With `minimum`, each cell keeps the lowest of its five
temperatures, so the line is the wall at its coolest gap. With `over=gap` and no function, the
sweep's limit decides. The limit on the wall is `at_most(125.0)`, so a hotter wall is a worse one,
and `over=gap` means `over=gap => maximum`. A quantity whose limit is an `at_least` would get
`minimum`. Here are the three beside each other:

```@example questions
line(over) = [round(r.value; digits=1) for r in table(collapse(study, wall; versus=power, over))]
@assert line(gap) == line(gap => maximum) # hide
@assert all(line(gap => minimum) .< line(gap => maximum)) # hide
(; given=line(gap => maximum), from_limit=line(gap), coolest=line(gap => minimum))
```

The coolant temperature has no limit in this sweep, so it always needs the function written out, as
in `collapse(study, channel.T => last; versus=power, over=gap => maximum)`, the hottest outlet over
the gaps.

[`required`](@ref STREAM.Studies.required) takes `over` too. This is the power that keeps the wall
within its limit whichever gap is built, and it is the power the worst gap allows:

```@example questions
any_gap = required(study, wall; solve_for=power, over=gap => maximum)
@assert only(table(any_gap)).value ≈
        minimum(r.value for r in table(required(study, wall; solve_for=power, versus=gap))
                if r.safe === :below)
any_gap
```

## Ask for a value that is not a limit

[`required`](@ref STREAM.Studies.required) looks for the declared limit unless `equals` names
another value. The power that brings the outlet to 60 °C, labelled as the outlet:

```@example questions
sixty = required(study, channel.T => last => Label("Outlet temperature", "°C");
                 solve_for=power, versus=gap, equals=60.0)
plot(sixty)
```

The outlet temperature has no declared limit, so the answer gives the power and says nothing
about which side of it to stay on.

## Solve for the dimension

Any swept parameter can be the one solved for. The gap that keeps the wall within its limit, at
each power:

```@example questions
needed = required(study, wall; solve_for=gap, versus=power)
```

```@example questions
plot(needed; shade=true)
```

At the lower powers every gap swept is wide enough, and a triangle at the end of the range
says that the limit lies beyond it. [Find out why a case has no result](study_holes.md)
explains these marks.

A solve at one of the powers found above checks it:

```@example questions
row = first(table(sixty))
sol = solve_steady(sys, [channel.inlet.ṁ => 0.6, gap => row.gap, power => row.value])
@assert isapprox(last(sol[channel.T]), 60.0; atol=0.5)
```

[`profile`](@ref STREAM.Studies.profile) answers on that one solution too. A solution carries no
labels, so the axis is named by the variable:

```@example questions
plot(profile(sol, channel.T))
```

The [Studies reference](../reference/studies.md) lists every question a study answers and every
part of a figure.
