# Studies

A study goes from a compiled model to a figure in three steps: [`sweep`](@ref STREAM.Studies.sweep)
solves the model over the values you give, a question turns the solutions into an answer, and
`plot(answer)` draws it. The tables below start from what you want to see. A sweep solves steady
states, or with `times` a transient from each. A study of transients has `:time` as its last
parameter, and one transient from [`solve_transient`](@ref) answers the same questions with `:time`
as its only one.

## Set up the sweep

The call is `sweep(sys, op, p => values, r => values; ...)`. Each of these is a keyword of it:

| You want | Write | Shown in |
|:---|:---|:---|
| a margin, or anything else computed from a solution | `output=sol -> (; T_max=maximum(sol[q]))` | [A parameter study](../tutorials/10_parameter_study.md) |
| a limit, one for a quantity, for the figures and the questions to use | `limits=[q => at_most(125.0)]` | [A parameter study](../tutorials/10_parameter_study.md) |
| a name and a unit on the axes | `labels=[q => Label("Wall temperature", "°C")]` | [A parameter study](../tutorials/10_parameter_study.md) |
| a case turned down although it solved | `check=sol -> bad(sol) ? "the reason" : nothing` | [Find out why a case has no result](../howto/study_holes.md) |
| an uncertainty on every output | `uncertainties=[p => Uncertainty(systematic_relative=0.02)]` | [Judge a study on its uncertainty](../howto/study_uncertainty.md) |
| one case, with its limits and labels | `sweep(sys, op; limits=..., labels=...)`, with nothing swept | [Show a temperature over the fuel](../howto/study_fields.md) |
| a transient in every case | `times=0.0:0.1:10.0, overrides=[sys.pump.dP_pump => 0.0]` | [Ask a transient the questions of a study](../howto/study_transients.md) |
| a trip in it | `callbacks=machine_callbacks(sys, machine), machines=[machine]` | [Ask a transient the questions of a study](../howto/study_transients.md) |
| another solver, or a bound on its work | `solver=DynamicSS(Rodas5P())`, `maxiters=1000` | [Ask your own question of a study](../howto/study_questions.md) |

Two sweeps of the same question, such as one that solves again the cases another got wrong, are
one study with `merge(first, second)`, as [Ask your own question of a
study](../howto/study_questions.md) shows.

## Find the question

In these, `study` is the sweep, `p` and `r` are parameters it swept, and `q` is a quantity with a
limit declared in it. A quantity with no limit takes a reducer, as in `q => maximum`.

| You want | Write | Shown in |
|:---|:---|:---|
| a quantity along the channel, with a line for each case | `profile(study, q; along=cell_centers(channel))` | [A parameter study](../tutorials/10_parameter_study.md) |
| the worst cell against a parameter | `collapse(study, q; versus=p)` | [A parameter study](../tutorials/10_parameter_study.md) |
| the worst cell as a map over two parameters | `collapse(study, q; versus=(p, r))` | [A parameter study](../tutorials/10_parameter_study.md) |
| the outlet | `collapse(study, q => last; versus=p)` | [Ask your own question of a study](../howto/study_questions.md) |
| which cell is the hottest | `collapse(study, q => argmax => Label("Hottest cell"); versus=p)` | [Ask your own question of a study](../howto/study_questions.md) |
| the power each limit allows | `required(study, q; solve_for=p, versus=r)` | [A parameter study](../tutorials/10_parameter_study.md) |
| the dimension each limit needs | the same, solving for a design knob | [Ask your own question of a study](../howto/study_questions.md) |
| only the limit that is met first | `binding(answer)`, of a `required` | [A parameter study](../tutorials/10_parameter_study.md) |
| where a quantity reaches a value that is not a limit | `required(study, q => last; solve_for=p, versus=r, equals=60.0)` | [Ask your own question of a study](../howto/study_questions.md) |
| a temperature over the fuel | `field(study, sys.cell.fuel; at=[p => 6.0e4, r => 0.3])` | [Show a temperature over the fuel](../howto/study_fields.md) |
| the same of one solution, with no study | `field(sol, sys.cell.fuel)`, `profile(sol, channel.T)` | [Show a temperature over the fuel](../howto/study_fields.md) |
| a quantity against time, for a transient | `collapse(sol, q => maximum; versus=:time)` | [Ask a transient the questions of a study](../howto/study_transients.md) |
| the highest value each cell reaches in a transient | `profile(sol, q; over=:time => maximum)` | [Ask a transient the questions of a study](../howto/study_transients.md) |
| the power a transient allows | `required(study, q; solve_for=p, over=:time)` | [Ask a transient the questions of a study](../howto/study_transients.md) |
| when a transient reaches a value | `required(sol, q => maximum; solve_for=:time, equals=95.0)` | [Ask a transient the questions of a study](../howto/study_transients.md) |
| the worst value over a parameter, in place of one line for each | `collapse(study, q; versus=p, over=r => maximum)` | [Ask your own question of a study](../howto/study_questions.md) |
| a margin with its uncertainty, or its conservative edge | `uncertainties` in the sweep, then `bound=:conservative` | [Judge a study on its uncertainty](../howto/study_uncertainty.md) |
| the cases with no result, and why | `holes(study)` | [Find out why a case has no result](../howto/study_holes.md) |
| the numbers behind any answer | `DataFrame(table(answer))` | [A parameter study](../tutorials/10_parameter_study.md) |

`at=[s => value]` picks cases by a third parameter `s`, and `at=[s => [value, other]]` several.
Left free, `s` gives a line for each of its values. `over=s => maximum` takes the answer over them
instead, or over those `at` picks, and `over=s` alone takes each quantity at its worst for its
limit. A map needs `s` fixed, taken over or put on `col`, and a field needs every parameter fixed
or taken over.
`sigma` sets the width of the uncertainty band.

## Get the figure you want

Here `s` is a parameter the answer leaves free.

| You want | Write |
|:---|:---|
| another title, scale, range or size | `plot(answer; axis=(; title="Margin", yscale=log10), figure=(; size=(600, 360)))` |
| a panel for each value of a parameter, or for each quantity, in one unit | `plot(answer; col=s)`, `plot(answer; col=:quantity)` |
| a parameter told apart by line style or marker | `plot(answer; linestyle=s)` |
| the unsafe side shaded | `plot(answer; shade=true)` |
| the place each line of a `profile` meets its limit, which a `collapse` marks without asking | `plot(answer; crossing=true)` |
| the value at each place a line meets its limit | `plot(answer; crossing=(; label=true))` |
| the systematic part of the uncertainty band | `plot(answer; band=(; split=true))` |
| the legend inside the axis, or under it | `plot(answer; legend=(; position=:rt))`, `plot(answer; legend=(; position=:bottom))` |
| a part left out | `plot(answer; legend=false)` |
| a part restyled | `plot(answer; limit=(; color=:black, label="design limit"))` |
| a line straight through a case with no result | `plot(answer; bridge=(; plain=true))` |
| which values were read across a case with no result | `plot(answer; across_hole=true)` |
| other levels or colors on a map | `plot(answer; contour=(; levels=1:0.5:4, colormap=:inferno))` |
| several answers in one figure, or lines of your own | `plot!(ax, answer)` |
| the same look on every figure | `look!(; palette=["#c0392b", "#16a085"])` |

[Change how a study's figure looks](../howto/study_figures.md) shows most of these at work, and
[the figures' entries](@ref study-figures) list every part of a figure and what it takes.

## The module

```@docs
STREAM.Studies
```

## Sweeping

```@docs
STREAM.Studies.sweep
STREAM.Studies.Sweep
STREAM.Studies.Label
STREAM.Studies.at_least
STREAM.Studies.at_most
STREAM.Studies.Limit
STREAM.Studies.issafe
STREAM.Studies.holes
Base.merge(::STREAM.Studies.Sweep, ::STREAM.Studies.Sweep)
```

## Questions

```@docs
STREAM.Studies.profile
STREAM.Studies.collapse
STREAM.Studies.required
STREAM.Studies.binding
STREAM.Studies.field
STREAM.Studies.crossings
```

## Answers

```@docs
STREAM.Studies.AbstractAnswer
STREAM.Studies.Profile
STREAM.Studies.Collapsed
STREAM.Studies.Required
STREAM.Studies.Field
STREAM.Studies.table(::STREAM.Studies.AbstractAnswer)
```

## [Figures](@id study-figures)

These come with a Makie backend, such as CairoMakie.jl. `plot` is the one to read first: it
lists the layers of a figure.

```@autodocs
Modules = [Base.get_extension(STREAM, :STREAMMakieExt)]
Private = true
Order = [:function]
Filter = f -> f in (CairoMakie.plot, CairoMakie.plot!)
```

```@docs
STREAM.Studies.look
STREAM.Studies.look!
STREAM.Studies.study_theme
STREAM.Studies.limit!
STREAM.Studies.shade!
STREAM.Studies.crossings!
STREAM.Studies.unmet!
STREAM.Studies.across_hole!
STREAM.Studies.holes!
STREAM.Studies.legend!
STREAM.Studies.legend_blocks
```

## A solid of your own

```@docs
STREAM.Studies.cell_outlines
STREAM.Studies.cell_axes
```
