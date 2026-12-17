# Change how a study's figure looks

`plot(answer)` draws the answer to a question asked of a [`sweep`](@ref STREAM.Studies.sweep).
This page changes such a figure: its text, its colors, and what is drawn at all. It uses the
plate of [A parameter study](../tutorials/10_parameter_study.md) with fewer cells:

```@example figures
using STREAM
using STREAM.Components: Pump, HeatExchanger, HeatDiffusion, Slab, ChannelAndContacts
using STREAM.Assemblies: inseries, symmetric_plate
using STREAM.Thresholds
using STREAM.Studies: sweep, collapse, required, at_least, at_most, Label, look, look!,
    study_theme, limit!, crossings!, legend!, legend_blocks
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
nothing # hide
```

```@example figures
margins(sol) = (; threshold_analysis(sol, channel; osv=s -> q_OSV_saha_zuber(s) ./ s.q_flux)...,
                T_wall=sol[channel.T_wall_left])
study = sweep(sys, Pair[], power => (10:10:80) .* 1e3, flow => [0.3, 0.35, 0.4]; output=margins,
              limits=[:osv => at_least(1.3), :T_wall => at_most(125.0)],
              labels=[power => Label("Power per plate", "kW", 1e-3),
                      flow => Label("Mass flow", "kg/s"), :osv => Label("OSV ratio"),
                      :T_wall => Label("Wall temperature", "°C")])
osv = collapse(study, :osv; versus=power)
nothing # hide
```

## Text, scales and size

`axis` and `figure` go to Makie's `Axis` and `Figure` as they are, and replace what the answer
would have written:

```@example figures
plot(osv; axis=(; title="Margin to significant void", yscale=log10, yticks=[1, 2, 5, 10]),
     figure=(; size=(600, 360)))
```

A name or a unit that is wrong on every figure is better fixed in the `labels` of the sweep.

## Choose what tells the lines apart

A free parameter takes color first, then line style, then marker. Name them to choose, or use
`col` to give each value a panel:

```@example figures
plot(osv; linestyle=flow)
```

```@example figures
plot(collapse(study, :T_wall; versus=power); col=flow)
```

## Leave a part out, or restyle it

Each thing drawn is a layer with a keyword: `lines`, `bridge`, `band`, `limit`, `shade`, `crossing`,
`unmet`, `holes`, `contour`, `cells`, `colorbar` and `legend`. A layer takes `false` to leave
it out, `true` to draw it, or what to change about it. `shade`, the unsafe side, and
`crossing`, the place a line meets its limit, are drawn only when asked for:

```@example figures
plot(osv; shade=true, crossing=true)
```

```@example figures
plot(osv; shade=(; color=:firebrick, alpha=0.12, hatch=false),
     limit=(; color=:firebrick, label="design limit"), legend=(; position=:rt))
```

A map has a `contour` layer in place of lines. It takes the levels and the colors, and
leaves a value outside the levels blank:

```@example figures
plot(collapse(study, :T_wall; versus=(power, flow));
     contour=(; levels=40:20:180, colormap=:Blues))
```

A keyword a layer does not have is an error that lists the ones it does. The entry of `plot`
under [Figures](@ref study-figures) has a table of the layers, and those of
[`limit!`](@ref STREAM.Studies.limit!), [`shade!`](@ref STREAM.Studies.shade!) and the other
layer functions say what each takes.

## Change every figure

[`look!`](@ref STREAM.Studies.look!) changes what later figures start from. Keep the old look to
put it back:

```@example figures
saved = look()
look!(; palette=["#c0392b", "#16a085"], limit=(; color=:black, linestyle=:dot),
      axis=(; xgridvisible=false))
fig = plot(required(study, :osv, :T_wall; solve_for=power, versus=flow))
look!(; saved...)
fig
```

## Draw into your own axes

For any other arrangement, `plot!` draws an answer into an axis and returns what it drew. The
layer functions add to that, and the rest is plain Makie:

```@example figures
with_theme(study_theme()) do
    fig = Figure(size=(860, 360))
    left = Axis(fig[1, 1]; xlabel="Power per plate [kW]", ylabel="OSV ratio")
    margin = plot!(left, osv)
    limit!(left, margin; inline=true)
    crossings!(left, margin)
    right = Axis(fig[1, 2]; xlabel="Mass flow [kg/s]", ylabel="Allowed power [kW]")
    plot!(right, required(study, :osv; solve_for=power, versus=flow))
    hlines!(right, 60.0; color=:black, linestyle=:dot)
    text!(right, 0.4, 60.0; text="operating power", align=(:right, :bottom))
    legend!(fig[1, 3], legend_blocks(margin))
    fig
end
```

The [Studies reference](../reference/studies.md) lists every question a study answers and every
part of a figure.
