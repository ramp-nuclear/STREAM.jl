# Judge a study on its uncertainty

A margin that clears its limit on paper may not clear it once the power calibration and the
flow measurement are allowed for. Give a [`sweep`](@ref STREAM.Studies.sweep) the uncertainty of
its inputs, and every output carries a band that the answers can be read on. The examples use the
plate of [A parameter study](../tutorials/10_parameter_study.md) with fewer cells:

```@example bounds
using STREAM
using STREAM.Components: Pump, HeatExchanger, HeatDiffusion, Slab, ChannelAndContacts
using STREAM.Assemblies: inseries, symmetric_plate
using STREAM.Thresholds
using STREAM.Studies: sweep, collapse, required, binding, table, at_least, at_most, Label
using STREAM.UQ: Uncertainty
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

## Sweep with uncertain inputs

`uncertainties` takes the same pairs as [`uq`](@ref STREAM.UQ.uq), explained in [Propagate input
uncertainties](uncertainty.md). Only what `output` returns carries a band, and each case costs a
derivative on top of its solve. The second argument of `sweep`, the operating point every case
starts from, is the empty list `Pair[]`, since the pump sets the flow:

```@example bounds
margins(sol) = (; threshold_analysis(sol, channel; chf=chfr(q_CHF_sudo_kaminaga))...,
                T_wall=sol[channel.T_wall_left])
study = sweep(sys, Pair[], power => (20:10:60) .* 1e3, flow => [0.2, 0.3]; output=margins,
              uncertainties=[power => Uncertainty(systematic_relative=0.02),
                             flow => Uncertainty(statistical_relative=0.03)],
              limits=[:chf => at_least(1.3), :T_wall => at_most(125.0)],
              labels=[power => Label("Power per plate", "kW", 1e-3),
                      flow => Label("Mass flow", "kg/s"), :chf => Label("CHF ratio"),
                      :T_wall => Label("Wall temperature", "°C")])
nothing # hide
```

## See the band

`sigma` is the number of standard deviations the band spans, on top of the systematic part.
`split=true` draws the systematic part darker inside it:

```@example bounds
plot(collapse(study, :chf; versus=power, sigma=2.0); band=(; split=true))
```

## Read the conservative edge

`bound=:conservative` takes the edge of the band nearer the limit: the lower for
[`at_least`](@ref STREAM.Studies.at_least), the upper for [`at_most`](@ref STREAM.Studies.at_most).
That edge becomes the line, and what is compared with the limit:

```@example bounds
low = collapse(study, :chf; versus=power, sigma=2.0, bound=:conservative)
plot(low; crossing=true)
```

`required` takes the same `bound`, each quantity on its own conservative edge:

```@example bounds
nominal = required(study, :chf, :T_wall; solve_for=power, versus=flow)
careful = required(study, :chf, :T_wall; solve_for=power, versus=flow, sigma=2.0,
                   bound=:conservative)
```

The limit that binds can change with the bound, when one quantity's band is wider than the
other's, so take [`binding`](@ref STREAM.Studies.binding) of the bound you judge by:

```@example bounds
columns = [:pump_ṁ0, :quantity, :bound, :value, :safe]
[DataFrame(table(binding(nominal)))[:, columns]; DataFrame(table(binding(careful)))[:, columns]]
```

The careful answer always allows less power:

```@example bounds
@assert all(c.value < r.value for (c, r) in zip(table(careful), table(nominal)))
```

The [Studies reference](../reference/studies.md) lists every question a study answers and every
part of a figure.
