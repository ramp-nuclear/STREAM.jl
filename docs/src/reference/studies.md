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
| when each run of a sweep tripped | `collapse(study, :t_trip => identity; versus=p, at=:time => 0.0)`, with the trip time an output, [as below](@ref study-trip-times) | [Ask a transient the questions of a study](../howto/study_transients.md) |
| the worst value over a parameter, in place of one line for each | `collapse(study, q; versus=p, over=r => maximum)` | [Ask your own question of a study](../howto/study_questions.md) |
| a margin with its uncertainty, or its conservative edge | `uncertainties` in the sweep, then `bound=:conservative` | [Judge a study on its uncertainty](../howto/study_uncertainty.md) |
| the cases with no result, and why | `holes(study)` | [Find out why a case has no result](../howto/study_holes.md) |
| the numbers behind any answer | `DataFrame(table(answer))` | [A parameter study](../tutorials/10_parameter_study.md) |

`sigma` sets the width of the uncertainty band.

### [A parameter that is not on an axis](@id study-over)

Say the sweep has a third parameter `s`, solved at 1, 2 and 3, and you ask for `q` against `p`.
These are the choices for `s`:

| Write | What you get |
|:---|:---|
| nothing | three lines, one for each value of `s` |
| `at=s => 2` | one line, at `s = 2` |
| `at=s => [1, 2]` | two lines |
| `over=s => maximum` | one line. Each cell of `q` keeps the highest of the three values it has at `s = 1, 2, 3` |
| `over=s => minimum` | the same with the lowest. Any function that takes a cell's values in order of `s` and returns one will do |
| `over=s` | the same, with the function chosen by the limit of `q`: `maximum` for an `at_most`, `minimum` for an `at_least`. A `q` with no limit is an error |
| `at=s => [1, 2], over=s => maximum` | one line, from the values at `s = 1` and `s = 2` alone |

`over` goes first, and works cell by cell. The reducer of `q` then picks among the cells, so
`collapse(study, q => last; versus=p, over=s => maximum)` is the last cell, at the highest value it
has over `s`.

A map over two parameters shows one value at each point, so give `s` to `at` or `over`, or draw a
panel for each of its values with `plot(answer; col=s)`. A field shows one case, so every parameter
goes to `at` or `over`.
[Ask your own question of a study](../howto/study_questions.md) works through `over` on an example.

### [Trip times](@id study-trip-times)

A sweep of transients keeps the time of each trip when `output` returns it. The machine still holds
the trip of the run just solved when `output` is called:

```julia
study = sweep(sys, op, p => values; times=0.0:0.1:10.0,
              callbacks=machine_callbacks(sys, machine), machines=[machine],
              output=sol -> (; t_trip=machine.t_state))
trips = collapse(study, :t_trip => identity; versus=p, at=:time => 0.0)
table(trips)  # a row for each value of p, with the time of its trip in `value`
```

`at` is needed because every output of such a study has a value at every one of the `times`. The
trip time is one number for the whole run, so it is the same at all of them, and `at=:time => 0.0`
reads it once. Without `at` there is a line for each time, all on top of each other. `identity` is
there because `t_trip` has no limit and is a single number, with no cells to pick from. A run that
never trips reads 0.0.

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
| larger text, lines and marks, for a slide | `plot(answer; scale=1.5)` |
| one look on several figures | `slide = Look(; scale=1.5, legend=(; position=:bottom))`, `plot(answer; look=slide)` |
| the same look on every figure | `look!(; palette=["#c0392b", "#16a085"])` |

[Change how a study's figure looks](../howto/study_figures.md) shows most of these at work, and
[the figures' entries](@ref study-figures) list every part of a figure and what it takes.

## [The words of a study](@id study-words)

| Word | What it means |
|:---|:---|
| study | a [`Sweep`](@ref STREAM.Studies.Sweep): the model, the values swept, and the solution of every case |
| case | one combination of the swept values, solved once |
| case with no result, or hole | a case whose solve failed, or that `check` turned down. [`holes`](@ref STREAM.Studies.holes) lists them |
| quantity | something read from a solution: a key of the sweep's outputs, a variable, or a function of the solution |
| reducer | a function that turns several values into one, such as `maximum` or `last`. In `q => maximum` it picks among the cells of `q`, and in `over=s => maximum` among the values a cell has over `s` |
| limit | a value a quantity must stay [`at_least`](@ref STREAM.Studies.at_least) or [`at_most`](@ref STREAM.Studies.at_most). The side it must stay on is safe, the other unsafe |
| answer | what a question returns: a table, which `plot` draws |
| profile | a quantity cell by cell, with a line for each case |
| curve | every case reduced to one number and drawn against one parameter: a [`collapse`](@ref STREAM.Studies.collapse) with one `versus` |
| map | the same against two parameters, as filled contours |
| field | a quantity over the cells of a solid |
| required | the value of one parameter at which a quantity meets its limit, against another parameter |
| binding | of several limits, the one met first |
| crossing | a place where a curve meets its limit, read off a straight line between the cases on either side |
| band | the range around a value from the uncertainties declared in the sweep: their systematic part plus `sigma` standard deviations of the statistical part, on either side |
| bridge | the dotted line a figure draws across a case with no result, between the solved cases on either side |
| layer | one thing a figure draws, such as the lines, the limit or the legend. A keyword of `plot` leaves it out, draws it or changes it |
| look | the colors, the sizes and the settings of every layer that a figure is drawn with: a [`Look`](@ref STREAM.Studies.Look) |
| told apart | lines that differ in a parameter, or in the quantity, are told apart by their color, their line style or their marker |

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

These come with a Makie backend, such as CairoMakie.jl. `plot` is the one to read first, and
[`Look`](@ref STREAM.Studies.Look) lists the layers of a figure and what else `plot` takes.

```@autodocs
Modules = [Base.get_extension(STREAM, :STREAMMakieExt)]
Private = true
Order = [:function]
Filter = f -> f in (CairoMakie.plot, CairoMakie.plot!)
```

```@docs
STREAM.Studies.Look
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
