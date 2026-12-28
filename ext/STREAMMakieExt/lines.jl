"""
    DrawnLines

What [`_draw!`](@ref) drew in one axis for a figure of lines, that of a
[`Profile`](@ref STREAM.Studies.Profile), of a [`Collapsed`](@ref STREAM.Studies.Collapsed)
against one parameter or of a [`Required`](@ref STREAM.Studies.Required): the `answer`, the
`rows` of it in this panel, and the axes' labels `x` and `y`.

Each of `lines` is one curve, a `NamedTuple` whose points are in the units of the axes and in
order of `x`:
- `x`, `y`: the points. `y` is `NaN` where there is no point: a case with no result, or a row
  of a `Required` with no one `value`, since its limit is met nowhere in the solved range or
  more than once
- `failed`: for each point, whether it is missing because its case gave no result. A dotted
  line, the bridge, is drawn across those alone
- `lower`, `upper`: the edges at each point of the band, the range the uncertainty gives the
  value, when the rows have them. `inner_lower`, `inner_upper`: those of its systematic part
- `color`, `linestyle`, `marker`: what it is drawn with
- `quantity`: the column of its quantity, and `rows`, the rows it was made from

`distinctions` holds the [`Distinction`](@ref)s that tell the lines apart, `look` the
[`Look`](@ref STREAM.Studies.Look) they are drawn with, and `notes` the legend entries of the
layers drawn so far. The docstring of the module, in `STREAMMakieExt.jl`, defines the words
used here.
"""
struct DrawnLines{A<:AbstractAnswer} <: Drawn
    answer::A
    rows::Vector{NamedTuple}
    lines::Vector
    distinctions::Vector
    x::Label
    y::Label
    look::Look
    notes::Vector{Pair{Any,String}}
end

"""
    _draw!(ax, answer, rows, col, look; color, linestyle, marker) -> DrawnLines

Draw `rows` of an answer into an axis as lines, from back to front:

- the band, a tint around each line that covers the uncertainty of its values
- the bridge, a dotted line over each gap that cases with no result leave in a line
- the lines themselves

Each is a layer, which the [`Look`](@ref STREAM.Studies.Look) shows or leaves out. `color`,
`linestyle` and `marker` choose what tells the lines apart, as [`_distinctions`](@ref) says.

Two kinds of answer are not lines and are drawn in `surfaces.jl`: a map, the filled contours of
a value over two parameters, and a field, the cells of a solid colored by their values.
"""
function _draw!(ax, a, rows, col, look; color, linestyle, marker)
    distinctions = _distinctions(a, col, look; color, linestyle, marker)
    x, y = _axes(a)
    plain = look.bridge.visible && look.bridge.plain
    lines = _make_lines(a, rows, distinctions, x, y, look, plain)
    d = DrawnLines(a, rows, lines, distinctions, x, y, look, Pair{Any,String}[])
    look.band.visible && _band!(ax, d)
    look.bridge.visible && _bridge!(ax, d)
    look.lines.visible && _lines!(ax, d)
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
case: the one that binds, whose limit is met first. They are one line, with each point colored
by its quantity.
"""
_isbinding(_) = false
_isbinding(a::Required) = length(a.quantities) > 1 && allunique(_case_columns.(a.rows))

"""
    Distinction

How the lines that differ in one column of the rows are told apart. The column is a swept
parameter, or `:quantity` where the figure draws several quantities. Lines with different
values in `column` are drawn with different values of one `attribute` of a line, `:color`,
`:linestyle` or `:marker`: a line whose value is `values[n]` is drawn with `drawn_with[n]`.
With the flow on color, `values` holds the flows swept and `drawn_with` a color for each.

The legend has a block for each column, which shows each of its values beside what it is
drawn with.
"""
struct Distinction
    attribute::Symbol
    column::Symbol
    values::Vector
    drawn_with::Vector
end

"""
    _tell_apart(answer, look, attribute, column) -> Distinction

Tell apart by `attribute` the values `column` has in the rows of an answer, in order, or for
quantities as they were asked for. Each takes the next of what the look has for the attribute,
as [`_choices`](@ref) gives it.

# Throws
- `ArgumentError`: when the column has more values than the look has for the attribute
"""
function _tell_apart(a, look, attribute, column)
    values = unique(getproperty.(a.rows, column))
    column === :quantity || sort!(values)
    choices = _choices(look, Val(attribute), column, length(values))
    length(choices) < length(values) && throw(ArgumentError(
        "$column has $(length(values)) values and the look has $(length(choices)) to tell " *
        "them apart by $attribute: put $column on color, which shades a number, or on col"))
    return Distinction(attribute, column, values, choices[eachindex(values)])
end

"""
    _distinctions(answer, col, look; color, linestyle, marker) -> Vector{Distinction}

Choose what tells the lines of an answer apart: a [`Distinction`](@ref) for each column whose
values differ between the lines.

`color`, `linestyle` and `marker` each name the column that attribute tells apart, or are
`nothing`. A column that differs between the lines and is not named takes the first attribute
left over, in the order color, line style, marker. Three columns need no attribute, since the
figure already keeps their values apart: the one along the x axis, the one `col` gives a
panel for each value of, and, on the answer of [`binding`](@ref STREAM.Studies.binding), the
quantity, which colors each point of the one line.

While no column takes the line style, the column on color takes it as well, as
[`_paired`](@ref) says.

# Throws
- `ArgumentError`: when two attributes name one column, or more columns differ than there are
  attributes left over
"""
function _distinctions(a, col, look; asked...)
    apart = [_x_column(a); isnothing(col) ? [] : _told_by(a, col);
             _isbinding(a) ? :quantity : []]
    differs(c) = haskey(first(a.rows), c) && !allequal(getproperty.(a.rows, c))
    named = Pair{Symbol,Symbol}[attribute => _told_by(a, key) for (attribute, key) in asked
                                if !isnothing(key)]
    allunique(last.(named)) ||
        throw(ArgumentError("color, linestyle and marker each take a parameter of their own"))
    left_over = [attribute for (attribute, key) in asked if isnothing(key)]
    unnamed = filter(c -> differs(c) && !(c in apart) && !(c in last.(named)),
                     [:quantity; _column.(a.study.parameters)])
    length(unnamed) > length(left_over) && throw(ArgumentError(
        "$(join(unnamed, ", ")) vary between the lines, more than color, linestyle and " *
        "marker can tell apart: put one on col, or fix it with at"))
    distinctions = [_tell_apart(a, look, attribute, column) for (attribute, column) in
                    [named; left_over[eachindex(unnamed)] .=> unnamed]]
    return [distinctions; _paired(distinctions, look)]
end

"""
    _paired(distinctions, look) -> Vector{Distinction}

A second [`Distinction`](@ref) of the column that color tells apart, by line style, so that
its lines can still be told apart where the colors cannot, as in a gray print. The `n`th value
takes the `n`th of the look's `color_linestyles`, and they start again when they run out. It
is empty when a column has the line style already, or when none has color.
"""
function _paired(distinctions, look)
    k = findfirst(d -> d.attribute === :color, distinctions)
    (isnothing(k) || any(d -> d.attribute === :linestyle, distinctions)) && return []
    (; column, values) = distinctions[k]
    linestyles = look.color_linestyles
    return [Distinction(:linestyle, column, values,
                        [linestyles[mod1(n, length(linestyles))] for n in eachindex(values)])]
end

"""
    _choices(look, Val(attribute), column, n) -> Vector

What the look has to draw the values of a column with, for one attribute: its `linestyles`,
its `markers`, or colors. The colors of quantities are the look's `palette`, whose colors have
no order. Those of the `n` values of a parameter are `n` steps along the look's `ramp`, as
[`_ramp`](@ref) takes them, so that a higher value has a later color.
"""
_choices(look, ::Val{:linestyle}, _, _) = look.linestyles
_choices(look, ::Val{:marker}, _, _) = look.markers
_choices(look, ::Val{:color}, column, n) =
    column === :quantity ? look.palette : _ramp(look, n)

"""
    _binder_color(drawn, row_or_quantity) -> color

The color that stands for a quantity on the figure of [`binding`](@ref STREAM.Studies.binding),
whose answer is one line with each point colored by the quantity that binds there, the one
whose limit is met first. The `n`th quantity of the answer has the `n`th color of the look's
`palette`, and the colors start again when they run out. For
`binding(required(study, :osv, :T_wall; ...))` a point where the wall temperature binds has
the second color.
"""
_binder_color(d, row) = _binder_color(d, row.quantity)
function _binder_color(d, quantity::Symbol)
    (; palette) = d.look
    return palette[mod1(findfirst(q -> _column(q) === quantity, d.answer.quantities),
                        length(palette))]
end

"""
    _make_lines(answer, rows, distinctions, x, y, look, plain) -> Vector{NamedTuple}

The rows as the lines of a [`DrawnLines`](@ref): one for each combination of values of the
columns the `distinctions` tell apart, with its points in the units of the axes `x` and `y`.
A case of a `Collapsed` with no result is a point with `y` `NaN`, which breaks the line there.
With `plain`, such cases are left out, as if they had not been swept, and the line runs
straight through.
"""
function _make_lines(a, rows, distinctions, x, y, look, plain)
    plain && (rows = filter(!_failed, rows))
    columns = Tuple(unique(d.column for d in distinctions))
    line_of(r) = NamedTuple{columns}(r)
    default = _default_style(a, look, allequal(line_of(r) for r in a.rows))
    return map(unique(line_of.(rows))) do line
        mine = sort(filter(r -> line_of(r) == line, rows); by=r -> r[_x_column(a)])
        style = (; (d.attribute => d.drawn_with[findfirst(==(line[d.column]), d.values)]
                    for d in distinctions)...)
        gaps = plain ? Float64[] : _gaps(a, first(mine))
        (; default..., style..., rows=mine, first(mine).quantity,
         _points(a, mine, gaps, x, y)...)
    end
end

"""
    _default_style(answer, look, alone) -> (; color, linestyle, marker)

What a line is drawn with where no [`Distinction`](@ref) says otherwise. A `Required`, and a
`Profile` that is `alone` in its figure, mark every point. The line of a `binding` answer is
in the look's `ink`, since its points take the colors of their quantities.
"""
function _default_style(a, look, alone)
    marked = a isa Required || a isa Profile && alone
    return (; color=_isbinding(a) ? look.ink : first(look.palette), linestyle=:solid,
            marker=marked ? :circle : nothing)
end

"""
    _points(answer, rows, gaps, x, y) -> (; x, y, failed, edges...)

The points of one line: its `rows` and a `NaN` at each of the `gaps`, the places along x where
a case gave no result, in order along the x axis and in the units of the axes. A row of a
[`Required`](@ref STREAM.Studies.Required) whose `safe` is `:mixed` meets its limit more than
once, so it has no one `value`: its point is `NaN` too, but not `failed`.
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

The `lines` layer: each line, and a marker of the layer's `markersize` on every point, or, on a
line with no `marker`, on a point that has a gap on either side and so no line to show it. On
the answer of `binding` each marker takes the color of what binds there.
"""
function _lines!(ax, d::DrawnLines)
    layer = _settings(d.look, :lines)
    (; markersize) = layer
    attributes = Base.structdiff(layer, (; markersize))
    for l in d.lines
        lines!(ax, l.x, l.y; l.color, l.linestyle, attributes...)
        alone = first.(filter(run -> length(run) == 1, _runs(isfinite.(l.y))))
        shown = isnothing(l.marker) ? alone : eachindex(l.y)
        color = _isbinding(d.answer) ? _binder_color.(Ref(d), l.rows[shown]) :
                get(attributes, :color, l.color)
        scatter!(ax, l.x[shown], l.y[shown]; color, marker=something(l.marker, :circle),
                 markersize)
    end
end

"""
    _bridge!(ax, drawn)

The `bridge` layer. A line breaks where cases gave no result, and the bridge is a straight
dotted line across each break, from the last solved point before it to the first one after.
A line is not carried on past its last solved point, and a point missing for another reason,
such as a row of a `Required` that meets its limit more than once, is not bridged.
"""
function _bridge!(ax, d::DrawnLines)
    (; linestyle, linewidth, alpha) = _settings(d.look, :bridge)
    for l in d.lines, run in _runs(.!isfinite.(l.y))
        ends = [first(run) - 1, last(run) + 1]
        checkbounds(Bool, l.y, ends) && all(l.failed[run]) || continue
        lines!(ax, l.x[ends], l.y[ends]; color=(l.color, alpha), linestyle, linewidth)
        _note!(d, LineElement(; color=(d.look.ink, alpha), linestyle, linewidth),
               "across a case\nwith no result")
    end
end

"""
    _band!(ax, drawn)

The `band` layer, on a sweep with uncertainties: around each line, the band from its `lower`
to its `upper` value, which are the systematic part of the uncertainty plus `sigma` standard
deviations of the statistical part to either side, and with `split` the systematic part alone
inside it. A
point whose neighbours along the line have no band has nothing to join its band to, so it gets
a vertical bar, `barwidth` wide. A line whose band has no width is left without one. Where a
point has a value and no band, as on a `Required` whose edges meet no limit in the solved
range, the legend says so.
"""
function _band!(ax, d::DrawnLines)
    d.answer.study.banded || return
    layer = _settings(d.look, :band)
    (; ink) = d.look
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
        _note!(d, PolyElement(; color=(ink, layer.alpha)), text)
        all(known .| isnan.(l.y)) ||
            _note!(d, MarkerElement(; marker=:circle, color=ink,
                                    _settings(d.look, :lines).markersize),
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
    _limit_lines(drawn, layer) -> Vector{<:NamedTuple}

The limits a figure of lines shows, `(; limit, y, name, text, color)` each, or one for all when
they agree. A `layer` whose color is `automatic` gives each its quantity's color when color
tells the quantities apart, and the look's `caution` otherwise. `limit!` draws them and
`shade!` shades past them.
"""
function _limit_lines(d::DrawnLines, layer)
    limited = [(l.quantity, _drawn_limit(d.answer, l.quantity))
               for l in unique(l -> l.quantity, d.lines)]
    filter!(!isnothing ∘ last, limited)
    shared = length(d.answer.quantities) == length(limited) > 1 && allequal(last.(limited))
    by_quantity = layer.color === Makie.automatic && !shared &&
                  any(t -> t.attribute === :color && t.column === :quantity, d.distinctions)
    return map(shared ? limited[1:1] : limited) do (quantity, limit)
        name = shared ? "limit" : _result_label(d.answer, quantity).text
        (; limit, y=limit.value * d.y.scale, name,
         text="$name = $(_in_unit(d.y, limit.value; given=true))",
         color=by_quantity ? first(l.color for l in d.lines if l.quantity === quantity) :
               _caution(d.look, layer))
    end
end

# A horizontal line at each limit, labelled in the legend or, with `inline`, beside the line on
# its safe side.
function Studies.limit!(ax, d::DrawnLines; given...)
    layer = _settings(d.look, :limit; given...)
    (; linestyle, linewidth, label) = layer
    fontsize = _fontsize(ax, layer)
    for (; limit, y, color, text) in _limit_lines(d, layer)
        hlines!(ax, y; color, linestyle, linewidth)
        label === false && continue
        text = label === true ? text : label
        if layer.inline
            side, rise = limit.safe === :above ? (:bottom, TEXT_GAP) : (:top, -TEXT_GAP)
            offset = (-TEXT_GAP, rise)
            text!(ax, lift(x -> Point2f(x, y), _edges(ax).right); text, color, fontsize,
                  offset=d.look.scale .* offset, align=(:right, side), FOLLOWS...)
        else
            _note!(d, LineElement(; color, linestyle, linewidth), text)
        end
    end
end
# The lines of a `Required` are where the limits are met, so there is no line to add. The
# keywords are still checked.
Studies.limit!(_, d::DrawnLines{<:Required}; given...) =
    (_settings(d.look, :limit; given...); nothing)

# The side of each limit line that is unsafe, to the edge of the axis.
function Studies.shade!(ax, d::DrawnLines; given...)
    layer = _settings(d.look, :shade; given...)
    (; left, right, bottom, top) = _edges(ax)
    limits = _limit_lines(d, layer)
    isempty(limits) && _nothing_to_shade()
    for (; limit, y, name, color) in limits
        paint = _hatch(d.look, merge(layer, (; color)))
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
    color = _hatch(d.look, _settings(d.look, :shade; given...))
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
    all(t -> t.column === :quantity, d.distinctions) || throw(ArgumentError(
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
    layer = _settings(d.look, :crossing; given...)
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
              align=(side, :bottom), offset=d.look.scale .* (gap, TEXT_GAP), FOLLOWS...)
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
Studies.crossings!(_, d::Drawn; given...) = (_settings(d.look, :crossing; given...); nothing)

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
    layer = _settings(d.look, :unmet; given...)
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
Studies.unmet!(_, d::Drawn; given...) = (_settings(d.look, :unmet; given...); nothing)

# An open circle on each value read across a case with no result.
function Studies.across_hole!(ax, d::DrawnLines; given...)
    (; markersize, strokewidth) = _settings(d.look, :across_hole; given...)
    style = (; marker=:circle, color=:white, markersize, strokewidth)
    for l in d.lines, (place, strokecolor) in _read_across(d, l)
        scatter!(ax, place; strokecolor, style...)
        _note!(d, MarkerElement(; strokecolor=d.look.ink, style...),
               "read across a case\nwith no result")
    end
end
Studies.across_hole!(_, d::Drawn; given...) =
    (_settings(d.look, :across_hole; given...); nothing)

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
_row_color(d, l, r) = _isbinding(d.answer) ? _binder_color(d, r) : l.color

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
    _note!(d, MarkerElement(; strokecolor=d.look.ink, style..., markersize), text)
end

# A block for each column the lines are told apart by, and on a `binding` answer one that names
# the color of each quantity.
function _told_apart(drawn::Tuple{DrawnLines,Vararg{DrawnLines}})
    d = first(drawn)
    (; answer, distinctions) = d
    blocks = [_legend_block(d, filter(t -> t.column === column, distinctions))
              for column in unique(t.column for t in distinctions)]
    _isbinding(answer) || return blocks
    names = unique(r.quantity for panel in drawn for r in panel.rows)
    return [blocks; (; title="binding", texts=[_result_label(answer, q).text for q in names],
                     elements=[MarkerElement(; color=_binder_color(d, q), marker=:circle,
                                             _settings(d.look, :lines).markersize)
                               for q in names])]
end

"""
    _legend_block(drawn, distinctions) -> (; title, elements, texts)

The legend block of one column, from the [`Distinction`](@ref)s that tell its values apart: for
each value, its text beside a line or a marker drawn as the lines with that value are, in ink
where color tells nothing apart, and with the width, the marker size and any color or line
style of the `lines` layer. The title is the column's label, and a block of quantities has
none.
"""
function _legend_block(d, distinctions)
    (; column, values) = first(distinctions)
    a, (; ink) = d.answer, d.look
    line_attributes = _settings(d.look, :lines)
    (; linewidth, markersize) = line_attributes
    own(keys...) = (; (k => line_attributes[k] for k in keys if haskey(line_attributes, k))...)
    elements = map(eachindex(values)) do n
        given = (; (t.attribute => t.drawn_with[n] for t in distinctions)...)
        haskey(given, :marker) &&
            return MarkerElement(; color=ink, markersize, given..., own(:color)...)
        return LineElement(; color=ink, linewidth, given..., own(:color, :linestyle)...)
    end
    column === :quantity && return (; title="", elements,
                                    texts=[_result_label(a, q).text for q in values])
    label = _label(a.study, only(filter(p -> _column(p) === column, a.study.parameters)))
    return (; title=_axis_text(label), elements, texts=_as_given.(values .* label.scale))
end
