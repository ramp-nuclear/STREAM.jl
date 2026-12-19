"""
    plot(answer; color, linestyle, marker, col, figure=(;), axis=(;), layers...) -> Figure

Draw the answer to a question asked of a [`Sweep`](@ref STREAM.Studies.Sweep): lines for a
[`Profile`](@ref STREAM.Studies.Profile), a [`Required`](@ref STREAM.Studies.Required) and a
[`Collapsed`](@ref STREAM.Studies.Collapsed) against one parameter, a filled contour map for one
against two, and the solid's own cells for a [`Field`](@ref STREAM.Studies.Field).

# Arguments
- `color`, `linestyle`, `marker`: the parameter each tells the lines apart by, or
  `:quantity`. What varies and is not named takes the next free one. While no parameter takes
  the line style, the lines told apart by color take the look's `color_linestyles` in turn
- `col`: the parameter, or `:quantity`, that gives each of its values a panel
- `figure`, `axis`: attributes for Makie's `Figure` and `Axis`, which replace what the answer
  would write: `axis=(; title="Margin", yscale=log10)`. The figure is as large as its axes, of
  the look's `size`, and its keys need; `figure=(; size)` fixes it, and the axes then keep
  their shape inside it. Its `fontsize` sizes the text, and the look's widths, marker sizes and
  gaps with it
- `layers`: one keyword for each thing drawn. It takes `false` to leave the layer out, `true`
  to draw it as [`look`](@ref STREAM.Studies.look) says, or a `NamedTuple` of changes to that.
  A width or a size given here is drawn as given, whatever the size of the text

| layer | without asking | what it draws |
|:--|:--|:--|
| `lines` | yes | the lines |
| `bridge` | yes | a dotted straight line across cases with no result, between solved ones; `(; plain=true)` draws the line through as if they were not swept |
| `band` | yes | the uncertainty band; `(; split=true)` shows its systematic part |
| `contour`, `cells` | yes | the body of a map and of a field. They take changes only |
| `limit` | yes | the declared limits, [`limit!`](@ref STREAM.Studies.limit!) |
| `shade` | no | the unsafe side, [`shade!`](@ref STREAM.Studies.shade!) |
| `crossing` | on a `Collapsed` | where each curve meets its limit, [`crossings!`](@ref STREAM.Studies.crossings!); `(; label=true)` writes the value there |
| `unmet` | yes | limits not met in the solved range, [`unmet!`](@ref STREAM.Studies.unmet!) |
| `across_hole` | no | which values were read across a case with no result, [`across_hole!`](@ref STREAM.Studies.across_hole!) |
| `holes` | yes | the part of a map with no result, [`holes!`](@ref STREAM.Studies.holes!) |
| `colorbar`, `legend` | yes | the keys. The legend's `position` is `:right`, `:bottom`, or `:lt`, `:lb`, `:rt` or `:rb` inside the axis; without one it is at the right of lines and under a map or a field |

`lines`, `contour`, `cells`, `colorbar` and `legend` pass their keywords on to Makie.

# Throws
- `ArgumentError`: for an answer with no rows, quantities of different units on one axis, more
  parameters than there are ways to tell lines apart, or a keyword a layer does not take
"""
function Makie.plot(
    a::AbstractAnswer;
    col=nothing,
    figure=(;),
    axis=(;),
    limit=true,
    shade=false,
    crossing=a isa Collapsed,
    unmet=true,
    across_hole=false,
    holes=true,
    colorbar=true,
    legend=true,
    body...,
)
    _check_rows(a)
    given = merge(look().figure, figure)
    return with_theme(study_theme(; fontsize=get(given, :fontsize, BASE_FONTSIZE))) do
        panels = _panels(a, col)
        fig = Figure(; given...)
        shape = _shape(_size(a, col), given)
        axes = map(enumerate(panels)) do (k, panel)
            Axis(fig[1, k]; shape..., _axis(a, panel.title, k)..., axis...)
        end
        length(axes) > 1 && linkaxes!(axes...)
        drawn = map(axes, panels) do ax, panel
            d = plot!(ax, a; panel.rows, col, body...)
            isempty(panel.rows) && text!(ax, 0.5, 0.5; text="no result", space=:relative,
                                         align=(:center, :center), color=look().ink)
            _add!(limit!, ax, d, limit)
            _add!(shade!, ax, d, shade)
            _add!(crossings!, ax, d, crossing)
            _add!(unmet!, ax, d, unmet)
            _add!(across_hole!, ax, d, across_hole)
            _add!(holes!, ax, d, holes)
            return d
        end
        scale = _scale(fig.scene)
        _keys!(fig, drawn, _layer(:colorbar, colorbar, scale),
               _layer(:legend, legend, scale); sized=haskey(given, :size))
        isnothing(col) || isempty(_subtitle(a)) || Makie.Label(
            fig[0, 1:length(axes)], _subtitle(a); color=look().ink)
        haskey(given, :size) || resize_to_layout!(fig)
        return fig
    end
end

"""
    plot!(ax, answer; rows=table(answer), color, linestyle, marker, col, lines, bridge, band,
          contour, cells) -> drawn

Draw an answer into an axis, without its limits or a legend, and return what was drawn for
[`limit!`](@ref STREAM.Studies.limit!), [`shade!`](@ref STREAM.Studies.shade!),
[`crossings!`](@ref STREAM.Studies.crossings!), [`unmet!`](@ref STREAM.Studies.unmet!),
[`across_hole!`](@ref STREAM.Studies.across_hole!), [`holes!`](@ref STREAM.Studies.holes!) and
[`legend_blocks`](@ref STREAM.Studies.legend_blocks) to add to.

The keywords are those of `plot`. `rows` draws only some of the answer's rows, and `col` names
what differs between them and the rest, so that the lines are not told apart by it.
"""
function Makie.plot!(ax::Axis, a::AbstractAnswer; rows=a.rows, col=nothing, body...)
    _check_rows(a)
    known = _keywords(a)
    issubset(keys(body), known) || throw(ArgumentError(
        "this figure takes no $(join(setdiff(keys(body), known), ", ")); its own keywords are " *
        join(known, ", ")))
    _ismap(a) && return _draw_map!(ax, a, rows; body...)
    return _draw!(ax, a, rows, col; body...)
end

"""
    _keywords(answer) -> Tuple

The keywords of `plot!` for what an answer is drawn as.
"""
_keywords(a) = _ismap(a) ? (:contour,) : (:color, :linestyle, :marker, :lines, :bridge, :band)
_keywords(::Field) = (:cells,)

"""
    _check_rows(answer)

Throw an `ArgumentError` when an answer has no rows to draw.
"""
_check_rows(a) =
    isempty(a.rows) && throw(ArgumentError("there is nothing to draw: no case has a result"))

"""
    Drawn

What `plot!` drew into one axis, which the other layers read so that they agree with it:
[`DrawnLines`](@ref), [`DrawnMap`](@ref) or [`DrawnField`](@ref). Each keeps the `answer`, the
`rows` drawn, and in `notes` the legend entries of the layers added so far, as
`element => text` pairs.
"""
abstract type Drawn end

"""
    _note!(drawn, element, text)

Add a legend entry to the notes of `drawn`. The legend shows each text once, so a layer notes
its entry for every mark it draws.
"""
_note!(d::Drawn, element, text) = push!(d.notes, element => text)

"""
    _add!(layer!, ax, drawn, given)

Call a layer function as a keyword of `plot` asks: not at all for `false`, or with the changes
`given`.
"""
_add!(layer!, ax, drawn, given::Bool) = given && layer!(ax, drawn)
_add!(layer!, ax, drawn, given::NamedTuple) = layer!(ax, drawn; given...)
_add!(_, _, _, given) = throw(ArgumentError(
    "a layer takes false, true or a NamedTuple of changes, not $(repr(given))"))

"""
    _drawn_limit(answer, column) -> Limit or nothing

The limit of the quantity in `column`, or `nothing` when what is drawn is not a value of the
quantity, such as a position.
"""
_drawn_limit(a, column) = _limit(a.study, _quantity(a, column))
function _drawn_limit(a::Union{Collapsed,Required}, column)
    k = findfirst(q -> _column(q) === column, a.quantities)
    return _result_limit(a.study, a.quantities[k], a.labels[k])
end

"""
    _nothing_to_shade()

Throw the error of `shade!` on a figure where nothing drawn has a limit.
"""
_nothing_to_shade() = throw(ArgumentError(
    "nothing drawn has a limit, so there is no unsafe side to shade: declare one in the " *
    "sweep, for a result with no label of its own"))

"""
    _ismap(answer) -> Bool
    _islines(answer) -> Bool

Whether an answer is drawn as a map, a `Collapsed` against two parameters, or as lines. A
`Field` is neither.
"""
_ismap(::AbstractAnswer) = false
_ismap(a::Collapsed) = length(a.versus) == 2
_islines(a::AbstractAnswer) = !_ismap(a)
_islines(::Field) = false

"""
    _panels(answer, col) -> Vector{<:NamedTuple}

The panels of a figure, `(; title, rows)` each: one with every row and no `col`, else one for
each value of the parameter or `:quantity` that `col` names, in order. A value of a parameter
whose every case has no result keeps its panel, with no rows.
"""
_panels(a, ::Nothing) = [(; title=_subtitle(a), a.rows)]
function _panels(a, col)
    column = _told_by(a, col)
    cases = col === :quantity ? a.rows : [a.rows; _missed(a)]
    levels = unique(getproperty.(cases, column))
    col === :quantity || sort!(levels)
    return [(; title=col === :quantity ? _result_label(a, level).text :
                     _describe(a.study, [col => level]),
             rows=filter(r -> r[column] == level, a.rows)) for level in levels]
end

"""
    _missed(answer) -> Vector{<:NamedTuple}

The cases of an answer with no result. A `Required` keeps them as rows of its own.
"""
_missed(a) = a.missed
_missed(::Required) = NamedTuple[]

"""
    _told_by(answer, key) -> Symbol

The column of the parameter or `:quantity` that `key` names, which must be in the rows.
"""
function _told_by(a, key)
    column = _column(key)
    haskey(first(a.rows), column) ||
        throw(ArgumentError("$column is not in this answer, so nothing can be told apart by it"))
    return column
end

"""
    _size(answer, col) -> (width, height)

The size of each axis of a figure, from the look: that of a figure of lines or a map, of a
field, or with `col`, of one panel.
"""
_size(_, ::Nothing) = look().size.lines
_size(::Field, ::Nothing) = look().size.field
_size(_, _) = look().size.panel

"""
    _shape(size, figure) -> NamedTuple

The attributes that give an axis its `size`, `(width, height)`. In a figure whose attributes
`figure` give it a size of its own, the axis takes the shape of `size` alone, as large as its
place allows.
"""
_shape((width, height), figure) =
    haskey(figure, :size) ? (; aspect=AxisAspect(width / height)) : (; width, height)

"""
    _axis(answer, title, k) -> NamedTuple

The attributes of the axis of panel `k`. A figure of lines has a grid and a map or a field
has none, and an axis that counts cells has [`_cell_ticks`](@ref), unless the look's `axis`
entry says otherwise.
"""
function _axis(a, title, k)
    x, y = _axes(a)
    own(key, default) = get(look().axis, key, default)
    return (; title, xlabel=_axis_text(x), ylabel=k == 1 ? _axis_text(y) : "",
            yticklabelsvisible=k == 1, xgridvisible=own(:xgridvisible, _islines(a)),
            ygridvisible=own(:ygridvisible, _islines(a)),
            xticks=own(:xticks, _counts_cells(a) ? _cell_ticks : Makie.automatic))
end

"""
    _counts_cells(answer) -> Bool

Whether the x axis is the number of the cell, as on a `Profile` asked for without `along`. The
axes of a `Field` are lengths.
"""
_counts_cells(_) = false
_counts_cells(a::Profile) = all(r -> r.along == r.cell, a.rows)

"""
    _cell_ticks(low, high) -> StepRange

The ticks of an axis that counts cells and shows `low` to `high`: every cell, or every 2nd, 5th,
10th, 20th and so on, whichever is the first to give at most eight.
"""
function _cell_ticks(low, high)
    step = first(m * 10^k for k in 0:9 for m in (1, 2, 5) if high - low <= 7 * m * 10^k)
    return (max(1, ceil(Int, low / step)) * step):step:floor(Int, high)
end

"""
    _axis_text(label) -> String

The text of a label on an axis or a legend title, with its unit in brackets, or the unit
alone for a label with no text.
"""
function _axis_text(l::Label)
    isempty(l.unit) && return l.text
    isempty(l.text) && return l.unit
    return "$(l.text) [$(l.unit)]"
end

"""
    _axes(answer) -> (x, y)

The [`Label`](@ref STREAM.Studies.Label)s of the two axes.
"""
_axes(a::Field) = a.axes
_axes(a::Required) = (_label(a.study, _versus(a)), _label(a.study, a.solve_for))
_axes(a::Collapsed) =
    (_label(a.study, first(a.versus)),
     _ismap(a) ? _label(a.study, last(a.versus)) : _value_label(a))
function _axes(a::Profile)
    x = _counts_cells(a) ? Label("Cell") :
        _lookup(a.study.labels, :along, Label("Position"))
    return x, _value_label(a)
end

"""
    _versus(answer::Required) -> parameter

The parameter a `Required` is drawn against, which it must have been asked with.
"""
_versus(a::Required) = isnothing(a.versus) ?
    throw(ArgumentError("pass versus to required, to draw its answer against a parameter")) :
    a.versus

"""
    _value_label(answer) -> Label

What the values of an answer are: the label of its one quantity, with its reducer, or, for
several, their shared unit alone, since the legend names each.
"""
function _value_label(a)
    labels = _value_labels(a)
    allequal((l.unit, l.scale) for l in labels) || throw(ArgumentError(
        "$(join((l.text for l in labels), ", ")) have different units or scales, so they do " *
        "not share an axis: draw them separately"))
    length(labels) == 1 && return only(labels)
    return Label("", first(labels).unit, first(labels).scale)
end

"""
    _value_labels(answer) -> Vector{Label}

The label of each quantity of an answer: its own, or, on a `Collapsed`, the quantity's with the
name of its reducer in front.
"""
_value_labels(a) = [_label(a.study, q) for q in a.quantities]
_value_labels(a::Collapsed) = map(a.quantities, a.reducers, a.labels) do q, reducer, own
    isnothing(own) || return own
    (; text, unit, scale) = _label(a.study, q)
    return Label(_reducer_text(reducer) * text, unit, scale)
end

"""
    _reducer_text(reducer) -> String

The name of a reducer as it goes in front of a quantity, as `"max "`. An anonymous function has
none.
"""
function _reducer_text(f)
    f === identity && return ""
    f === minimum && return "min "
    f === maximum && return "max "
    return startswith(string(nameof(f)), '#') ? "" : "$(nameof(f)) "
end

"""
    _subtitle(answer) -> String

What the axes do not say: the targets of a `Required`, the parameters held at one value, and
the bound.
"""
function _subtitle(a)
    s = a.study
    held = [p => only(l) for (p, l) in zip(s.parameters, s.levels)
            if length(l) == 1 && !any(f -> _same(first(f), p), a.at)]
    return join(filter(!isempty, [_targets(a), _describe(s, [a.at; held]), _bound(a)]), "; ")
end

"""
    _targets(answer) -> String

The values a `Required` meets, such as `Coolant rise = 20 K`. Other answers have none.
"""
_targets(_) = ""
_targets(a::Required) = join(unique(map(a.rows) do r
    label = _result_label(a, r.quantity)
    "$(label.text) = $(_in_unit(label, r.target; given=true))"
end), ", ")

"""
    _bound(answer) -> String

Which curve the values follow when it is not the nominal one, such as `upper bound, 2σ`.
"""
_bound(_) = ""
_bound(a::Union{Collapsed,Required}) =
    a.bound === :nominal ? "" :
    "$(a.bound) bound" * (a.sigma == 1 ? "" : ", $(_number(a.sigma))σ")

"""
    _keys!(fig, drawn, colorbar, legend; sized)

Add the color bar and the legend of the panels `drawn` to a figure. A map or a field has its
color bar at the right. The legend goes where its `position` says, or with none, at the right
of lines and under a map or a field. A legend under the axes stacks its blocks, each in as
many columns as fit the width of the figure, as [`_wrap!`](@ref) finds. `sized` says whether
the figure was given a size. The axes then fill its width, whatever that of the legend.
"""
function _keys!(fig, drawn, colorbar, legend; sized)
    panels = length(drawn)
    surface = !_islines(first(drawn).answer)
    barred = surface && !isnothing(colorbar)
    barred && Colorbar(fig[1, panels + 1], first(drawn).body;
                       label=_axis_text(first(drawn).value), labelcolor=look().ink,
                       colorbar...)
    isnothing(legend) && return
    position = something(legend.position, surface ? :bottom : :right)
    haskey(INSIDE, position) || position in (:right, :bottom) || throw(ArgumentError(
        "a legend's position is :right, :bottom, or inside the axis :lt, :lb, :rt or :rb, " *
        "not :$position"))
    blocks, rest = legend_blocks(drawn...), Base.structdiff(legend, (; position=0))
    isempty(blocks) && return
    columns = panels + barred
    if position === :bottom
        # Measured before the legend is added, whose own width would count.
        room = _room(fig)
        _wrap!(legend!(fig[2, 1:columns], blocks; tellheight=true, tellwidth=!sized, rest...),
               blocks, room)
    elseif position === :right
        legend!(fig[1, columns + 1], blocks; rest...)
    else
        halign, valign = INSIDE[position]
        legend!(fig[1, panels], blocks; tellwidth=false, tellheight=false, halign, valign,
                margin=_scale(fig.scene) .* ntuple(_ -> LEGEND_MARGIN, 4), rest...)
    end
end

"""
    _room(fig) -> Real

The width a legend under the axes may take: that of what the figure holds, or, for a figure
given a size, that size inside the figure's padding.
"""
function _room(fig)
    held = Makie.GridLayoutBase.determinedirsize(fig.layout, Makie.GridLayoutBase.Col())
    (; left, right) = fig.layout.alignmode[].padding
    return something(held, first(Makie.widths(fig.scene.viewport[])) - left - right)
end

"""
    _wrap!(legend, blocks, room)

Lay out the entries of each block of a legend in as many columns as fit in the width `room`,
and in no more than the longest block has entries. A legend too wide in one column keeps
one.
"""
function _wrap!(leg, blocks, room)
    leg.nbanks[] = maximum(b -> length(b.texts), blocks)
    while leg.nbanks[] > 1 && first(leg.layoutobservables.autosize[]) > room
        leg.nbanks[] -= 1
    end
end

"""
The `position`s of a legend inside the axis, and the alignment each gives it.
"""
const INSIDE =
    (; lt=(:left, :top), lb=(:left, :bottom), rt=(:right, :top), rb=(:right, :bottom))

"""
The space between a legend inside the axis and the edges of the axis, for text of size
[`BASE_FONTSIZE`](@ref).
"""
const LEGEND_MARGIN = 10

# A figure with nothing to explain gets no legend, and a block with no title no room for
# one.
function Studies.legend!(position, blocks; kwargs...)
    isempty(blocks) && return
    titles = [isempty(b.title) ? nothing : b.title for b in blocks]
    return Legend(position, getproperty.(blocks, :elements), getproperty.(blocks, :texts),
                  titles; kwargs...)
end

# What tells the lines apart comes first, then the notes of the layers, each text once.
function Studies.legend_blocks(drawn::Drawn...)
    notes = unique(last, [note for d in drawn for note in d.notes])
    layers = (; title="", elements=first.(notes), texts=last.(notes))
    return [_told_apart(drawn); isempty(notes) ? [] : [layers]]
end

"""
    _told_apart(drawn) -> Vector{<:NamedTuple}

The legend blocks of what the lines are told apart by. A map or a field has none, since its
color bar says what its colors are.
"""
_told_apart(_) = []
