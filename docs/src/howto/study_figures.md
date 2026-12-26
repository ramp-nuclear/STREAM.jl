# Change how a study's figure looks

`plot(answer)` draws the answer to a question asked of a [`sweep`](@ref STREAM.Studies.sweep).
This page takes one such figure, the margin to significant void against power, and changes its
text, its lines and what is drawn at all. It uses the plate of [A parameter
study](../tutorials/10_parameter_study.md) with fewer cells:

```@example figures
using STREAM
using STREAM.Components: Pump, HeatExchanger, HeatDiffusion, Slab, ChannelAndContacts
using STREAM.Assemblies: inseries, symmetric_plate
using STREAM.Thresholds
using STREAM.Studies: sweep, collapse, required, at_least, at_most, Label, Look, look, look!,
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

The pump sets the flow, so the operating point the cases start from is empty, `Pair[]`:

```@example figures
margins(sol) = (; threshold_analysis(sol, channel; osv=s -> q_OSV_saha_zuber(s) ./ s.q_flux)...,
                T_wall=sol[channel.T_wall_left])
study = sweep(sys, Pair[], power => (10:10:80) .* 1e3, flow => [0.3, 0.35, 0.4]; output=margins,
              limits=[:osv => at_least(1.3), :T_wall => at_most(125.0)],
              labels=[power => Label("Power per plate", "kW", 1e-3),
                      flow => Label("Mass flow", "kg/s"), :osv => Label("OSV ratio"),
                      :T_wall => Label("Wall temperature", "°C")])
osv = collapse(study, :osv; versus=power)
plot(osv)
```

## Text, scales and size

`axis` and `figure` go to Makie's `Axis` and `Figure` as they are, and replace what the answer
would have written. Here they add a title and put the ratio on a log scale:

```@example figures
plot(osv; axis=(; title="Margin to significant void", yscale=log10, yticks=[1, 2, 5, 10]))
```

The axes have the size the look gives them, 480 by 300, and the figure grows to fit them and
the legend. A `size` in `figure` fixes the figure instead, and the axes keep their shape, as
large as the legend leaves room for.

`scale` multiplies the size of the text and of every width, marker size and gap together.
They are given for a `scale` of 1, with text of size 13, and so is a width given to a layer,
such as `lines=(; linewidth=1)`. The `fontsize` in `figure` sizes the text alone.

The legend at the right takes width from the axes, so a narrow figure puts it under them,
with `legend=(; position=:bottom)`, where the entries of each block fill as many columns as
the figure's width holds. There it takes height from the axes of a figure given a size, and no
width. This one is 85 mm wide, for a journal column, in 8 pt text:

```@example figures
plot(osv; scale=8 / 13, figure=(; size=(241, 250)), legend=(; position=:bottom))
```

A name or a unit that is wrong on every figure is better fixed in the `labels` of the sweep.

## Choose what tells the lines apart

A free parameter takes color first, then line style, then marker. While no parameter takes
the line style, the lines told apart by color also take the look's `color_linestyles` in
turn, so that they can be told apart without their colors. Name one to choose. With
`linestyle`, the flows are drawn in one color with a style each:

```@example figures
plot(osv; linestyle=flow)
```

`col` gives each value a panel instead:

```@example figures
plot(osv; col=flow)
```

## Leave a part out, or restyle it

Each thing drawn is a layer with a keyword: `lines`, `bridge`, `band`, `limit`, `shade`, `crossing`,
`unmet`, `across_hole`, `holes`, `contour`, `cells`, `colorbar` and `legend`. A layer takes
`false` to leave it out, `true` to draw it, or what to change about it. Without the limit and
the places the lines meet it:

```@example figures
plot(osv; limit=false, crossing=false)
```

`crossing` marks each of those places with a dot and a line down to the axis. A `collapse`
has it without asking, and a `profile` when asked. `shade`, the unsafe side, is drawn only
when asked for, and `crossing=(; label=true)` writes the value at each place, read off a
straight line between the cases on either side. `across_hole`, drawn only when asked for too,
marks the values read across a case with no result, as [Find out why a case has no
result](study_holes.md) shows:

```@example figures
plot(osv; shade=true, crossing=(; label=true))
```

A `NamedTuple` changes a layer. Here the shade and the limit turn red, the shade loses its
hatching, the limit gets a name of its own and the legend moves inside the axis:

```@example figures
plot(osv; shade=(; color=:firebrick, alpha=0.12, hatch=false),
     limit=(; color=:firebrick, label="design limit"), legend=(; position=:rt))
```

A map has a `contour` layer in place of lines. This is the same ratio over the power and the
flow:

```@example figures
map_osv = collapse(study, :osv; versus=(power, flow))
plot(map_osv)
```

The layer takes the levels and the colors, and leaves a value outside the levels blank, here
every ratio below 1.3:

```@example figures
plot(map_osv; contour=(; levels=[1.3, 2, 3, 5, 8, 12], colormap=:plasma))
```

A keyword a layer does not have is an error that lists the ones it does. The entry of
[`Look`](@ref STREAM.Studies.Look) under [Figures](@ref study-figures) has a table of the
layers, and those of [`limit!`](@ref STREAM.Studies.limit!),
[`shade!`](@ref STREAM.Studies.shade!) and the other layer functions say what each takes.

## Keep a look, and use it again

Every keyword above but `color`, `linestyle`, `marker` and `col` changes an entry of the
figure's look. A [`Look`](@ref STREAM.Studies.Look) holds such changes as a value, and `plot`
takes it as `look`, with more changes after it. Here `ramp` changes the colors the flows take,
`color_linestyles` leaves their lines solid, `limit` draws the limit dotted and black, and
`axis` closes the box around the axis:

```@example figures
boxed = Look(; ramp=:plasma, color_linestyles=[:solid], limit=(; color=:black, linestyle=:dot),
             axis=(; topspinevisible=true, rightspinevisible=true))
plot(osv; look=boxed, shade=true)
```

[`look!`](@ref STREAM.Studies.look!) makes a look the one every later figure starts from:
`look!(boxed)`, or `look!(; scale=1.5)` for the changes alone. Keep the old one, `saved = look()`,
to put it back with `look!(saved)`.

## Draw into your own axes

For any other arrangement, `plot!` draws an answer into an axis and returns what it drew. Here
the figure goes into an axis of your own, beside the wall temperature of the same cases. The
layer functions add the limits and the crossings, and plain Makie marks an operating power:

```@example figures
wall = collapse(study, :T_wall; versus=power)
with_theme(study_theme()) do
    fig = Figure(size=(860, 440))
    left = Axis(fig[1, 1]; xlabel="Power per plate [kW]", ylabel="OSV ratio")
    margin = plot!(left, osv)
    limit!(left, margin)
    crossings!(left, margin)
    right = Axis(fig[1, 2]; xlabel="Power per plate [kW]", ylabel="Wall temperature [°C]")
    hottest = plot!(right, wall)
    limit!(right, hottest)
    vlines!.((left, right), 40.0; color=:black, linestyle=:dot)
    text!(right, 40.0, 50.0; text="operating power", align=(:left, :bottom), offset=(4, 0))
    legend!(fig[2, 1:2], legend_blocks(margin, hottest); orientation=:horizontal, tellheight=true)
    fig
end
```

The [Studies reference](../reference/studies.md) lists every question a study answers and every
part of a figure.
