# Show a temperature over the fuel

[`field`](@ref STREAM.Studies.field) shows a quantity on the cells of a solid. It answers on one
steady solution, with no study at all, and on one case of a
[`sweep`](@ref STREAM.Studies.sweep), where the limits and labels declared in the sweep are
drawn too. The examples use the plate of [A parameter
study](../tutorials/10_parameter_study.md) with fewer cells:

```@example fields
using STREAM
using STREAM.Components: Pump, HeatExchanger, HeatDiffusion, Slab, ChannelAndContacts
using STREAM.Assemblies: inseries, symmetric_plate
using STREAM.Thresholds
using STREAM.Studies: sweep, field, table, at_most, Label
using STREAM.Utilities: cosine_shape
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
fuel_T = sys.cell.fuel.T
nothing # hide
```

## Draw one solution

Name the solution and the solid:

```@example fields
sol = solve_steady(sys, [power => 6.0e4, flow => 0.3])
plot(field(sol, sys.cell.fuel))
```

The cells' outlines come from the solid, so nothing has to be said about its mesh. The plate is
1.27 mm thick and 0.6 m long, and each axis has its own scale. A solution carries no limits and
no labels, so the colorbar is named by the variable and nothing marks a limit.
[`profile`](@ref STREAM.Studies.profile) answers on a solution in the same way, along a channel.

## Draw it with a limit

Limits and labels are declared in `sweep`, and nowhere else. A sweep with nothing swept is the
one case its operating point gives, and it carries them:

```@example fields
labels = [power => Label("Power per plate", "kW", 1e-3), flow => Label("Mass flow", "kg/s"),
          fuel_T => Label("Plate temperature", "°C")]
hot_case = sweep(sys, [power => 6.0e4, flow => 0.3]; limits=fuel_T => at_most(125.0), labels)
hot = field(hot_case, sys.cell.fuel)
plot(hot)
```

The dashed line encloses the cells past the limit. `shade` hatches those cells, and `cells`
changes how all of them are drawn:

```@example fields
plot(hot; shade=(; alpha=0.0, spacing=8), cells=(; strokewidth=0.5, colormap=:inferno))
```

## Draw one case of a study

A study of several cases is drawn one case at a time. `at` picks the case, so it takes a value
for every parameter swept. The second argument of `sweep`, the operating point every case starts
from, is the empty list `Pair[]`, since the pump sets the flow:

```@example fields
study = sweep(sys, Pair[], power => [4.0e4, 6.0e4], flow => [0.3, 0.4];
              limits=fuel_T => at_most(125.0), labels)
plot(field(study, sys.cell.fuel; at=[power => 4.0e4, flow => 0.4]))
```

The case at 60 kW and 0.3 kg/s is the one drawn above:

```@example fields
same = table(field(study, sys.cell.fuel; at=[power => 6.0e4, flow => 0.3]))
@assert [r.value for r in same] ≈ [r.value for r in table(hot)]
```

## Another quantity

A third argument takes anything with a value for each cell of the solid: a variable, a name the
sweep's `output` returns, or a function of the solution. Here, how much hotter each cell is than
the coolest:

```@example fields
above_coolest(sol) = sol[fuel_T] .- minimum(sol[fuel_T])
rise = field(sol, sys.cell.fuel, above_coolest)
plot(rise; colorbar=(; label="Above the coolest cell [K]"))
```

## Read the values

The table has a row for each cell, with its center in `x` and `z`:

```@example fields
hottest = argmax(r -> r.value, table(hot))
(; hottest.x, hottest.z, hottest.value)
```

The plate is cooled on both faces, so the hottest cell is one of the two beside its middle plane:

```@example fields
@assert abs(hottest.x - 0.00127 / 2) < 0.00127 / 4
```

## A solid of another shape

A [`Slab`](@ref STREAM.Components.Slab) and a [`Cylinder`](@ref STREAM.Components.Cylinder) are
drawn as they are. For a body of your own, add methods of
[`cell_outlines`](@ref STREAM.Studies.cell_outlines), the corners of each cell, and
[`cell_axes`](@ref STREAM.Studies.cell_axes), the names of the two directions.

The [Studies reference](../reference/studies.md) lists every question a study answers and every
part of a figure.
