"""
    DrawnLines

What [`_draw!`](@ref) drew in one axis for a `Profile`, a `Collapsed` against one parameter or a
`Required`: the `answer`, the `rows` of it in this panel, and the axes' labels `x` and `y`.

Each of `lines` is one curve, a `NamedTuple` whose points are in the units of the axes and in
order of `x`:
- `x`, `y`: the points. `y` is `NaN` where there is no point: a case with no result, a row of a
  `Required` that is `:mixed` or has no `value`
- `failed`: for each point, whether it is missing because its case gave no result. The bridge
  crosses only those
- `lower`, `upper`, `inner_lower`, `inner_upper`: the edges of the band at each point, when the
  rows have them
- `color`, `linestyle`, `marker`: what it is drawn with
- `quantity`: the column of its quantity, and `rows`, the rows it was made from

`styles` holds what the lines are told apart by, as [`_styles`](@ref) returns it,
`line_attributes` the `lines` layer they are drawn with, which the legend draws its entries
with too, `scale` the figure's [`_scale`](@ref), and `notes` the legend entries of the layers
drawn so far.
"""
struct DrawnLines{A<:AbstractAnswer} <: Drawn
    answer::A
    rows::Vector{NamedTuple}
    lines::Vector
    styles::Vector
    x::Label
    y::Label
    line_attributes::NamedTuple
    scale::Float64
    notes::Vector{Pair{Any,String}}
end

"""
    _draw!(ax, answer, rows, col; color, linestyle, marker, lines, bridge, band) -> DrawnLines

The body of a figure of lines, which `plot!` draws for every answer that is not a map or a
field: the band behind, then the bridges, then the lines. `color`, `linestyle` and `marker` are
the parameters the lines are told apart by, as `plot` takes them, and `lines`, `bridge` and
`band` the three layers.
"""
function _draw!(ax, a, rows, col; color=nothing, linestyle=nothing, marker=nothing,
                lines=true, bridge=true, band=true)
    styles = _styles(a, col; color, linestyle, marker)
    x, y = _axes(a)
    scale = _scale(ax)
    joint = _layer(:bridge, bridge, scale)
    plain = !isnothing(joint) && joint.plain
    # With the lines left out, the legend still draws its entries as the look does.
    line_attributes = something(_layer(:lines, lines, scale), _layer(:lines, true, scale))
    d = DrawnLines(a, rows, _make_lines(a, rows, styles, x, y, plain), styles, x, y,
                   line_attributes, scale, Pair{Any,String}[])
    _add!(_band!, ax, d, band)
    _add!(_bridge!, ax, d, bridge)
    lines === false || _lines!(ax, d)
    return d
end

"""
    _x_column(answer) -> Symbol

The column of the rows that goes along the x axis: the position in a `Profile`, `versus` in a
`Collapsed` and a `Required`.
"""
_x_column(::Profile) = :along
_x_column(a::Collapsed) = _column(first(a.versus))
_x_column(a::Required) = _column(_versus(a))

"""
    _isbinding(answer) -> Bool

Whether the rows are those [`binding`](@ref STREAM.Studies.binding) keeps, one quantity per
case. They are one line, whose points are colored by the quantity that binds there.
"""
_isbinding(_) = false
_isbinding(a::Required) = length(a.quantities) > 1 && allunique(_case_columns.(a.rows))

"""
    _styles(answer, col; color, linestyle, marker) -> Vector{NamedTuple}

What the lines of an answer are told apart by, one `(; channel, column, levels, values)` for
each channel in use: the `channel`, `:color`, `:linestyle` or `:marker`, gives each of the
`levels` of `column` one of its `values`.

A channel `plot` names takes the column named. Every other column that varies between the rows
takes the next free channel, in the order color, line style, marker, unless the figure shows it
some other way: on the x axis, by panel through `col`, or, on the answer of `binding`, by the
color of each point. When line style is still free, it tells apart the column color does too,
as [`_paired`](@ref) says.

# Throws
- `ArgumentError`: when two channels name one parameter, or more columns vary than there are
  channels left to tell them apart
"""
function _styles(a, col; asked...)
    shown = [_x_column(a); isnothing(col) ? [] : _told_by(a, col);
             _isbinding(a) ? :quantity : []]
    varies(c) = haskey(first(a.rows), c) && !allequal(getproperty.(a.rows, c))
    named = Pair{Symbol,Symbol}[channel => _told_by(a, key) for (channel, key) in asked
                                if !isnothing(key)]
    allunique(last.(named)) ||
        throw(ArgumentError("color, linestyle and marker each take a parameter of their own"))
    free = [channel for (channel, key) in asked if isnothing(key)]
    untold = filter(c -> varies(c) && !(c in shown) && !(c in last.(named)),
                    [:quantity; _column.(a.study.parameters)])
    length(untold) > length(free) && throw(ArgumentError(
        "$(join(untold, ", ")) vary between the lines, more than color, linestyle and marker " *
        "can tell apart: put one on col, or fix it with at"))
    styles = [_style(a, channel, column)
              for (channel, column) in [named; free[eachindex(untold)] .=> untold]]
    return [styles; _paired(styles)]
end

"""
    _paired(styles) -> Vector{NamedTuple}

The style that gives the levels of the column color tells apart a line style each as well,
so that they can be told apart without their colors. The `n`th level also takes the `n`th of
the look's `color_linestyles`, cycling. There is none when line style is taken, or when color
is not in use.
"""
function _paired(styles)
    k = findfirst(s -> s.channel === :color, styles)
    (isnothing(k) || any(s -> s.channel === :linestyle, styles)) && return []
    (; column, levels) = styles[k]
    linestyles = look().color_linestyles
    return [(; channel=:linestyle, column, levels,
             values=[linestyles[mod1(n, length(linestyles))] for n in eachindex(levels)])]
end

"""
    _style(answer, channel, column) -> NamedTuple

One entry of [`_styles`](@ref): the values of `column` in the rows, sorted unless they are
quantities, and the value of `channel` each one is drawn with.
"""
function _style(a, channel, column)
    levels = unique(getproperty.(a.rows, column))
    column === :quantity || sort!(levels)
    choices = _choices(Val(channel), column, length(levels))
    length(choices) < length(levels) && throw(ArgumentError(
        "$column has $(length(levels)) values and the look has $(length(choices)) to tell them " *
        "apart by $channel: put $column on color, which shades a number, or on col"))
    return (; channel, column, levels, values=choices[eachindex(levels)])
end

"""
    _choices(Val(channel), column, n) -> Vector

The values the look offers a channel: its line styles, its markers, or colors. Quantities take
the palette, and `n` values of a parameter a [`_ramp`](@ref) of `n` colors, so that their order
shows.
"""
_choices(::Val{:linestyle}, _, _) = look().linestyles
_choices(::Val{:marker}, _, _) = look().markers
_choices(::Val{:color}, column, n) = column === :quantity ? look().palette : _ramp(n)

"""
    _binder_color(answer, row_or_quantity) -> color

The palette color of a quantity, by its place in the answer's quantities. On the answer of
`binding` it shows which quantity binds at a point.
"""
_binder_color(a, row) = _binder_color(a, row.quantity)
_binder_color(a, quantity::Symbol) =
    look().palette[mod1(findfirst(q -> _column(q) === quantity, a.quantities),
                        length(look().palette))]

"""
    _make_lines(answer, rows, styles, x, y, plain) -> Vector{NamedTuple}

The rows as the lines of a [`DrawnLines`](@ref): one for each combination of the styles'
levels, with its points in the units of the axes `x` and `y`. A case of a `Collapsed` with no
result is a point with `y` `NaN`, which breaks the line there. With `plain`, such cases are left
out, as if they had not been swept, and the line runs straight through.
"""
function _make_lines(a, rows, styles, x, y, plain)
    plain && (rows = filter(!_failed, rows))
    columns = Tuple(unique(s.column for s in styles))
    line_of(r) = NamedTuple{columns}(r)
    default = _default_style(a, allequal(line_of(r) for r in a.rows))
    return map(unique(line_of.(rows))) do line
        mine = sort(filter(r -> line_of(r) == line, rows); by=r -> r[_x_column(a)])
        style = (; (s.channel => s.values[findfirst(==(line[s.column]), s.levels)]
                    for s in styles)...)
        gaps = plain ? Float64[] : _gaps(a, first(mine))
        (; default..., style..., rows=mine, first(mine).quantity,
         _points(a, mine, gaps, x, y)...)
    end
end

"""
    _default_style(answer, alone) -> (; color, linestyle, marker)

What a line is drawn with where no style says otherwise. A `Required`, and a `Profile` that is
`alone` in its figure, mark every point. The line of a `binding` answer is in ink, since its
points take the color of what binds.
"""
function _default_style(a, alone)
    marked = a isa Required || a isa Profile && alone
    return (; color=_isbinding(a) ? look().ink : first(look().palette), linestyle=:solid,
            marker=marked ? :circle : nothing)
end

"""
    _points(answer, rows, gaps, x, y) -> (; x, y, failed, edges...)

The points of one line: its `rows` and a `NaN` at each of the `gaps`, in order along the x
axis and in the units of the axes. A row of a `Required` that is `:mixed` has no one `value`, so
its point is `NaN` too, but not `failed`.
"""
function _points(a, rows, gaps, x, y)
    at = [getproperty.(rows, _x_column(a)); gaps]
    order = sortperm(at)
    column(c) = [getproperty.(rows, c) .* y.scale; fill(NaN, length(gaps))][order]
    edges = [c => column(c) for c in (:lower, :upper, :inner_lower, :inner_upper)
             if haskey(first(rows), c)]
    values = column(:value)
    failed = [_failed.(rows); trues(length(gaps))][order]
    a isa Required && (values[[r.safe === :mixed for r in rows]] .= NaN)
    return (; x=at[order] .* x.scale, y=values, failed, edges...)
end

"""
    _failed(row) -> Bool

Whether a row of a `Required` is one with no case solved.
"""
_failed(row) = get(row, :safe, nothing) === :unsolved

"""
    _gaps(answer, row) -> Vector

Where along the line through `row` a case gave no result. Only a `Collapsed` has such places: a
`Profile` is one case, and a `Required` has a row for every value it is drawn against.
"""
_gaps(_, _) = Float64[]
function _gaps(a::Collapsed, row)
    x = _x_column(a)
    others(r) = Base.structdiff(_case_columns(r), NamedTuple{(x,)})
    return Float64[m[x] for m in a.missed if others(m) == others(row)]
end

"""
    _lines!(ax, drawn)

The `lines` layer, with the drawn's `line_attributes`: each line, and a marker of their
`markersize` on every point, or, on a line with no `marker`, on a point that has a gap on
either side and so no line to show it. On the answer of `binding` each marker takes the color
of what binds there.
"""
function _lines!(ax, d::DrawnLines)
    (; markersize) = d.line_attributes
    attributes = Base.structdiff(d.line_attributes, (; markersize))
    for l in d.lines
        lines!(ax, l.x, l.y; l.color, l.linestyle, attributes...)
        alone = first.(filter(run -> length(run) == 1, _runs(isfinite.(l.y))))
        shown = isnothing(l.marker) ? alone : eachindex(l.y)
        color = _isbinding(d.answer) ? _binder_color.(Ref(d.answer), l.rows[shown]) :
                get(attributes, :color, l.color)
        scatter!(ax, l.x[shown], l.y[shown]; color, marker=something(l.marker, :circle),
                 markersize)
    end
end

"""
    _bridge!(ax, drawn; linestyle, linewidth, alpha, plain)

The `bridge` layer: a straight line across each run of cases with no result, joining the solved
points on either side. A line is not carried on past its last solved point, and a point missing
for another reason, such as a `Required` that is `:mixed`, is not bridged.
"""
function _bridge!(ax, d::DrawnLines; given...)
    (; linestyle, linewidth, alpha) = _layer(:bridge, values(given), _scale(ax))
    for l in d.lines, run in _runs(.!isfinite.(l.y))
        ends = [first(run) - 1, last(run) + 1]
        checkbounds(Bool, l.y, ends) && all(l.failed[run]) || continue
        lines!(ax, l.x[ends], l.y[ends]; color=(l.color, alpha), linestyle, linewidth)
        _note!(d, LineElement(; color=(look().ink, alpha), linestyle, linewidth),
               "across a case\nwith no result")
    end
end

"""
    _band!(ax, drawn; alpha, inner_alpha, split, barwidth)

The `band` layer, on a sweep with uncertainties: the band of each line, a range bar
`barwidth` wide where it is known at one point alone, and with `split` the systematic part
inside it. A line whose band has no width is left without one. Where a point has a value and
no band, as on a `Required` whose edges meet no limit in the solved range, the legend says so.
"""
function _band!(ax, d::DrawnLines; given...)
    d.answer.study.banded || return
    layer = _layer(:band, values(given), _scale(ax))
    text = "uncertainty, $(_number(d.answer.sigma))σ"
    for l in d.lines
        known = isfinite.(l.lower) .& isfinite.(l.upper)
        l.lower[known] == l.upper[known] && all(known .| isnan.(l.y)) && continue
        for run in _runs(known)
            x, low, high = l.x[run], l.lower[run], l.upper[run]
            if length(run) == 1
                rangebars!(ax, x, low, high; color=(l.color, layer.alpha),
                           linewidth=layer.barwidth)
                continue
            end
            band!(ax, x, low, high; color=(l.color, layer.alpha))
            layer.split && haskey(l, :inner_lower) &&
                band!(ax, x, l.inner_lower[run], l.inner_upper[run];
                      color=(l.color, layer.inner_alpha))
        end
        _note!(d, PolyElement(; color=(look().ink, layer.alpha)), text)
        all(known .| isnan.(l.y)) ||
            _note!(d, MarkerElement(; marker=:circle, color=look().ink,
                                    d.line_attributes.markersize),
                   "no band: an edge meets\nno limit in the solved range")
    end
end

"""
    _runs(mask) -> Vector{UnitRange{Int}}

The stretches of consecutive `true` in `mask`.
"""
function _runs(mask)
    edges = diff([false; mask; false])
    return UnitRange.(findall(==(1), edges), findall(==(-1), edges) .- 1)
end

"""
The distance between a label and the line or the point it names, for text of size
[`BASE_FONTSIZE`](@ref).
"""
const TEXT_GAP = 3

"""
Keywords for a mark that follows the axis and must not move its limits.
"""
const FOLLOWS = (; xautolimits=false, yautolimits=false)

"""
    _edges(ax) -> (; left, right, bottom, top)

The limits of an axis, as observables, for a mark that reaches to the edge of the axis and
follows it when the axis is zoomed.
"""
function _edges(ax)
    low, high = lift(minimum, ax.finallimits), lift(maximum, ax.finallimits)
    return (; left=lift(first, low), right=lift(first, high), bottom=lift(last, low),
            top=lift(last, high))
end

"""
    _behind!(plot, depth) -> plot

Put a plot behind the others.
"""
_behind!(plot, depth) = (translate!(plot, 0, 0, -depth); plot)

"""
    _limit_lines(drawn, layer, recolored) -> Vector{<:NamedTuple}

The limits a figure of lines shows, `(; limit, y, name, text, color)` each, or one for all when
they agree. Each takes its quantity's color when color tells the quantities apart, unless the layer
was `recolored`. `limit!` draws them and `shade!` shades past them.
"""
function _limit_lines(d::DrawnLines, layer, recolored)
    limited = [(l.quantity, _drawn_limit(d.answer, l.quantity))
               for l in unique(l -> l.quantity, d.lines)]
    filter!(!isnothing ∘ last, limited)
    shared = length(d.answer.quantities) == length(limited) > 1 && allequal(last.(limited))
    by_quantity = !recolored && !shared &&
                  any(s -> s.channel === :color && s.column === :quantity, d.styles)
    return map(shared ? limited[1:1] : limited) do (quantity, limit)
        name = shared ? "limit" : _result_label(d.answer, quantity).text
        (; limit, y=limit.value * d.y.scale, name,
         text="$name = $(_in_unit(d.y, limit.value; given=true))",
         color=by_quantity ? first(l.color for l in d.lines if l.quantity === quantity) :
               layer.color)
    end
end

# A horizontal line at each limit, labelled in the legend or, with `inline`, beside the line on
# its safe side.
function Studies.limit!(ax, d::DrawnLines; given...)
    layer = _layer(:limit, values(given), _scale(ax))
    (; linestyle, linewidth, label) = layer
    fontsize = _fontsize(ax, layer)
    for (; limit, y, color, text) in _limit_lines(d, layer, haskey(given, :color))
        hlines!(ax, y; color, linestyle, linewidth)
        label === false && continue
        text = label === true ? text : label
        if layer.inline
            side, rise = limit.safe === :above ? (:bottom, TEXT_GAP) : (:top, -TEXT_GAP)
            offset = (-TEXT_GAP, rise)
            text!(ax, lift(x -> Point2f(x, y), _edges(ax).right); text, color, fontsize,
                  offset=d.scale .* offset, align=(:right, side), FOLLOWS...)
        else
            _note!(d, LineElement(; color, linestyle, linewidth), text)
        end
    end
end
# The lines of a `Required` are where the limits are met, so there is no line to add. The
# keywords are still checked.
Studies.limit!(ax, ::DrawnLines{<:Required}; given...) =
    (_layer(:limit, values(given), _scale(ax)); nothing)

# The side of each limit line that is unsafe, to the edge of the axis.
function Studies.shade!(ax, d::DrawnLines; given...)
    layer = _layer(:shade, values(given), _scale(ax))
    (; left, right, bottom, top) = _edges(ax)
    limits = _limit_lines(d, layer, haskey(given, :color))
    isempty(limits) && _nothing_to_shade()
    for (; limit, y, name, color) in limits
        paint = _hatch(merge(layer, (; color)))
        box = limit.safe === :above ?
              lift((l, r, b) -> Rect2f(l, b, r - l, max(y - b, 0)), left, right, bottom) :
              lift((l, r, t) -> Rect2f(l, y, r - l, max(t - y, 0)), left, right, top)
        _behind!(poly!(ax, box; color=paint, FOLLOWS...), 10)
        _note!(d, PolyElement(; color=paint), length(limits) == 1 ? "unsafe" : "$name unsafe")
    end
end

# Everything between the first and the last value of `versus` but the region `_clear_region`
# finds, which is known to be safe. Between two neighbouring values of `versus` where both have
# such a region, the edge of the shading runs straight from one to the other. Next to a value
# with none, the strip between them is shaded from the bottom of the axis to the top. Past the
# first and the last value nothing is drawn.
function Studies.shade!(ax, d::DrawnLines{<:Required}; given...)
    color = _hatch(_layer(:shade, values(given), _scale(ax)))
    (; x, low, high, known) = _clear_region(d)
    (; bottom, top) = _edges(ax)
    clear = .!isnan.(low)
    for k in eachindex(x)[1:(end - 1)]
        clear[k] && clear[k + 1] && continue
        box = lift((b, h) -> Rect2f(x[k], b, x[k + 1] - x[k], h - b), bottom, top)
        _behind!(poly!(ax, box; color, FOLLOWS...), 10)
    end
    for run in filter(r -> length(r) > 1, _runs(clear))
        level(y) = fill(y, length(run))
        any(isfinite, high[run]) &&
            _behind!(band!(ax, x[run], high[run], lift(level, top); color, FOLLOWS...), 10)
        any(isfinite, low[run]) &&
            _behind!(band!(ax, x[run], lift(level, bottom), low[run]; color, FOLLOWS...), 10)
    end
    _note!(d, PolyElement(; color), _shade_text(d) * (known ? "" : "\nor not known"))
end

"""
    _shade_text(drawn) -> String

The legend text of the shading of a `Required`: "unsafe" when every target is the declared
limit, and "past the target" when `equals` gave another.
"""
_shade_text(d) =
    # Exact: without `equals`, `required` copies the limit's value into `target`.
    all(r -> r.target == _drawn_limit(d.answer, r.quantity).value, d.rows) ? "unsafe" :
    "past the target"

"""
    _clear_region(drawn) -> (; x, low, high, known)

The values of a `Required`'s `solve_for` known to be safe at each value `x` of `versus`, from
`low` to `high` in the units of the axes, as [`_clear_at`](@ref) finds them. `known` is whether
everything outside the region is known to be unsafe.

# Throws
- `ArgumentError`: when a quantity has no limit, the lines differ by more than the quantity, the
  quantities are safe on opposite sides, or there is one value of `versus`
"""
function _clear_region(d::DrawnLines{<:Required})
    (; answer, rows) = d
    any(r -> isnothing(_drawn_limit(answer, r.quantity)), rows) && _nothing_to_shade()
    all(s -> s.column === :quantity, d.styles) || throw(ArgumentError(
        "the lines differ by more than the quantity, so there is no one unsafe side to shade: " *
        "fix the other parameters with at, or put one on col"))
    sides = unique(r.safe for r in rows if r.safe in (:below, :above))
    length(sides) < 2 || throw(ArgumentError(
        "the quantities are safe on opposite sides, so there is no one unsafe side to shade"))
    column = _x_column(answer)
    xs = sort(unique(getproperty.(rows, column)))
    length(xs) > 1 ||
        throw(ArgumentError("shading a required figure takes at least two values of versus"))
    (; study, solve_for) = answer
    solved = study.levels[_dimension(study, solve_for)]
    side = isempty(sides) ? :below : only(sides)
    regions = [_clear_at(filter(r -> r[column] == x, rows), solved, side) for x in xs]
    low, high = getproperty.(regions, :low), getproperty.(regions, :high)
    return (; x=xs .* d.x.scale, low=low .* d.y.scale, high=high .* d.y.scale,
            known=all(r -> r.known, regions))
end

"""
    _clear_at(rows, solved, side) -> (; low, high, known)

The values of `solve_for` known to be safe at one value of `versus`, given the rows of every
quantity there, the values `solved` of `solve_for`, and the `side` the quantities are safe on.
A quantity is safe from the start of its solved range, or from its `value` when safe above it,
to the end of that range, or to its `value` when safe below it. The region is where all of them
are, up to the last value solved before a value in its `gaps`, or for a `side` of `:above`,
from the first one solved after it. It is `NaN` to `NaN` when there is none, or when a quantity
is safe nowhere, `:mixed` or `:unsolved`. `known` is whether what lies outside it is known to
be unsafe, which is so only when a quantity is safe nowhere: one end of a region is the end of
a solved range or a case with no result, past which nothing is known.
"""
function _clear_at(rows, solved, side)
    safe_from(r) = r.safe === :above ? max(r.value, r.from) : r.from
    safe_to(r) = r.safe === :below ? min(r.value, r.to) : r.to
    unsafe(r) = r.safe === :nowhere
    any(r -> unsafe(r) || r.safe in (:mixed, :unsolved), rows) &&
        return (; low=NaN, high=NaN, known=any(unsafe, rows))
    low, high = maximum(safe_from, rows), minimum(safe_to, rows)
    holes = [g for r in rows for g in r.gaps if low <= g <= high]
    if !isempty(holes) && side === :above
        low = solved[searchsortedfirst(solved, maximum(holes)) + 1]
    elseif !isempty(holes)
        high = solved[searchsortedfirst(solved, minimum(holes)) - 1]
    end
    return low <= high ? (; low, high, known=false) : (; low=NaN, high=NaN, known=false)
end

# A dashed line down to the x axis from each place a curve meets its limit, a marker there,
# and, with `label`, the value of the place.
function Studies.crossings!(ax, d::DrawnLines{<:Union{Profile,Collapsed}}; given...)
    layer = _layer(:crossing, values(given), _scale(ax))
    (; linestyle, linewidth, markersize, strokewidth) = layer
    fontsize = _fontsize(ax, layer)
    (; bottom) = _edges(ax)
    for l in d.lines, place in _crossed(d, l)
        met, target = place
        lines!(ax, lift(b -> [Point2d(met, b), place], bottom); l.color, linestyle, linewidth,
               FOLLOWS...)
        scatter!(ax, place; l.color, markersize, strokecolor=:white, strokewidth)
        layer.label || continue
        # On the side with more room, so that the number stays inside the axis.
        side, gap = 2met > sum(extrema(l.x)) ? (:right, -TEXT_GAP) : (:left, TEXT_GAP)
        text!(ax, lift(b -> Point2f(met, b), bottom); text=_number(met), l.color, fontsize,
              align=(side, :bottom), offset=d.scale .* (gap, TEXT_GAP), FOLLOWS...)
    end
end

"""
    _crossed(drawn, line) -> Vector{Point2d}

The places where a line of a `Profile` or a `Collapsed` meets the limit of its quantity, in the
units of the axes.
"""
function _crossed(d, (; quantity, x, y))
    limit = _drawn_limit(d.answer, quantity)
    isnothing(limit) && return Point2d[]
    target = limit.value * d.y.scale
    solved = isfinite.(y)
    return Point2d.(crossings(x[solved], y[solved], target), target)
end

# A required answer's points are already where the limits are met, and a map shows its limit as
# a contour. The keywords are still checked.
Studies.crossings!(ax, ::Drawn; given...) =
    (_layer(:crossing, values(given), _scale(ax)); nothing)

"""
The marker and the legend text of a limit a curve does not pass: by the side it is heading to the
limit on, or when that is neither, by what it is `safe`.
"""
const UNMET = (; below=(:dtriangle, "limit met below\nthe solved range"),
               above=(:utriangle, "limit met above\nthe solved range"),
               everywhere=(:circle, "safe at every\nsolved value"),
               nowhere=(:xcross, "unsafe at every\nsolved value"),
               unknown=(:circle, "target not met"))

# An open marker for each row with no plain crossing: at the end of the solved range for a
# limit not met there, and at every crossing of one met more than once.
function Studies.unmet!(ax, d::DrawnLines{<:Required}; given...)
    layer = _layer(:unmet, values(given), _scale(ax))
    unmet = [(l, r) for l in d.lines for r in l.rows if isnan(r.value) && r.safe !== :unsolved]
    spot((_, r)) = (r[_x_column(d.answer)] * d.x.scale, r.beyond === :below ? r.from : r.to)
    for (k, (l, r)) in enumerate(unmet)
        # Marks at one place are drawn around each other, so that each can be seen.
        larger = count(other -> spot(other) == spot((l, r)), unmet[(k + 1):end])
        _mark!(ax, d, layer, l, r, [last(spot((l, r)))],
               UNMET[r.beyond === :none ? r.safe : r.beyond]...; larger)
    end
    for l in d.lines, r in l.rows
        r.safe === :mixed && _mark!(ax, d, layer, l, r, r.crossings, :diamond,
                                    "limit met\nmore than once")
    end
end
Studies.unmet!(ax, ::Drawn; given...) = (_layer(:unmet, values(given), _scale(ax)); nothing)

# An open circle on each value read across a case with no result.
function Studies.across_hole!(ax, d::DrawnLines; given...)
    (; markersize, strokewidth) = _layer(:across_hole, values(given), _scale(ax))
    style = (; marker=:circle, color=:white, markersize, strokewidth)
    for l in d.lines, (place, strokecolor) in _read_across(d, l)
        scatter!(ax, place; strokecolor, style...)
        _note!(d, MarkerElement(; strokecolor=look().ink, style...),
               "read across a case\nwith no result")
    end
end
Studies.across_hole!(ax, ::Drawn; given...) =
    (_layer(:across_hole, values(given), _scale(ax)); nothing)

"""
    _read_across(drawn, line) -> Vector{<:Tuple}

The place, in the units of the axes, and the color of each value of a line that was read across a
case with no result: a point of a `Required` whose row says `across_hole`, or a place where
another line meets its limit.
"""
_read_across(d::DrawnLines{<:Required}, l) =
    [(Point2d(r[_x_column(d.answer)] * d.x.scale, r.value * d.y.scale), _row_color(d, l, r))
     for r in l.rows if r.across_hole && r.safe !== :mixed]
function _read_across(d, l)
    function isacross((met, _))
        k = searchsortedlast(l.x, met)
        return !isfinite(l.y[k]) || l.x[k] < met && !isfinite(l.y[k + 1])
    end
    return [(place, l.color) for place in _crossed(d, l) if isacross(place)]
end

"""
    _row_color(drawn, line, row) -> color

The color of a mark on a row of a `Required`: that of its line or, on a `binding` answer, of
what binds.
"""
_row_color(d, l, r) = _isbinding(d.answer) ? _binder_color(d.answer, r) : l.color

"""
How much larger each ring of `unmet!` drawn around another mark at the same place is than the
one inside it, as a share of the layer's marker size.
"""
const RING_GROWTH = 2 / 3

"""
    _mark!(ax, drawn, layer, line, row, y, marker, text; larger=0)

One mark of `unmet!`: an open `marker` at each of the values `y` of `solve_for`, at the row's
value of `versus`, in its [`_row_color`](@ref). `larger` grows it by `larger` times
[`RING_GROWTH`](@ref), so that it rings the marks drawn after it at the same place. `text` goes
to the legend.
"""
function _mark!(ax, d, layer, l, r, y, marker, text; larger=0)
    (; markersize, strokewidth) = layer
    style = (; marker, color=:white, strokewidth,
             markersize=markersize * (1 + RING_GROWTH * larger))
    strokecolor = _row_color(d, l, r)
    x = r[_x_column(d.answer)] * d.x.scale
    scatter!(ax, fill(x, length(y)), y .* d.y.scale; strokecolor, style...)
    _note!(d, MarkerElement(; strokecolor=look().ink, style..., markersize), text)
end

# A block for each style, and on a `binding` answer one that names the color of each quantity.
function _told_apart(drawn::Tuple{DrawnLines,Vararg{DrawnLines}})
    (; answer, styles, line_attributes) = first(drawn)
    blocks = [_style_block(answer, filter(s -> s.column === column, styles), line_attributes)
              for column in unique(s.column for s in styles)]
    _isbinding(answer) || return blocks
    names = unique(r.quantity for d in drawn for r in d.rows)
    return [blocks; (; title="binding", texts=[_result_label(answer, q).text for q in names],
                     elements=[MarkerElement(; color=_binder_color(answer, q), marker=:circle,
                                             line_attributes.markersize) for q in names])]
end

"""
    _style_block(answer, styles, line_attributes) -> (; title, elements, texts)

The legend block of the [`_styles`](@ref) of one column: for each level its value, and a line
or a marker drawn as the styles draw it, in ink where no color is given, with the width, the
marker size and any color or line style of the `lines` layer. A block of quantities has no
title.
"""
function _style_block(a, styles, line_attributes)
    (; column, levels) = first(styles)
    (; linewidth, markersize) = line_attributes
    own(keys...) = (; (k => line_attributes[k] for k in keys if haskey(line_attributes, k))...)
    elements = map(eachindex(levels)) do n
        given = (; (s.channel => s.values[n] for s in styles)...)
        haskey(given, :marker) &&
            return MarkerElement(; color=look().ink, markersize, given..., own(:color)...)
        return LineElement(; color=look().ink, linewidth, given..., own(:color, :linestyle)...)
    end
    column === :quantity && return (; title="", elements,
                                    texts=[_result_label(a, q).text for q in levels])
    label = _label(a.study, only(filter(p -> _column(p) === column, a.study.parameters)))
    return (; title=_axis_text(label), elements, texts=_as_given.(levels .* label.scale))
end
