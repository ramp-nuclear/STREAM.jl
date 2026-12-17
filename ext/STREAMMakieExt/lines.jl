"""
    DrawnLines

The lines of a `Profile`, a `Collapsed` or a `Required` in one axis. `lines` holds each with
its points in drawing units, its color and its quantity, and `styles` what tells them apart.
"""
struct DrawnLines{A<:AbstractAnswer} <: Drawn
    answer::A
    rows::Vector{NamedTuple}
    lines::Vector
    styles::Vector
    x::Label
    y::Label
    notes::Vector{Pair{Any,String}}
end

function _draw!(ax, a, rows, col; color=nothing, linestyle=nothing, marker=nothing,
                lines=true, bridge=true, band=true)
    styles = _styles(a, col; color, linestyle, marker)
    x, y = _axes(a)
    joint = _layer(:bridge, bridge)
    plain = !isnothing(joint) && joint.plain
    paths = _lines(a, rows, styles, x, y, plain)
    d = DrawnLines(a, rows, paths, styles, x, y, Pair{Any,String}[])
    _add!(_band!, ax, d, band)
    _add!(_bridge!, ax, d, bridge)
    _add!(_lines!, ax, d, lines)
    return d
end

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

What the lines of an answer are told apart by: `(; channel, column, levels, values)`, where
`values` holds the color, line style or marker of each of the `levels` of `column`. Whatever
varies between the lines and is not asked for takes the next free channel.
"""
function _styles(a, col; asked...)
    shown = [_x_column(a); isnothing(col) ? [] : _told_by(a, col);
             _isbinding(a) ? :quantity : []]
    varies(c) = haskey(first(a.rows), c) && !allequal(getproperty.(a.rows, c))
    channels = Pair{Symbol,Symbol}[k => _told_by(a, key) for (k, key) in asked
                                   if !isnothing(key)]
    allunique(last.(channels)) ||
        throw(ArgumentError("color, linestyle and marker each take a parameter of their own"))
    free = [k for (k, key) in asked if isnothing(key)]
    rest = filter(c -> varies(c) && !(c in shown) && !(c in last.(channels)),
                  [:quantity; _column.(a.study.parameters)])
    length(rest) > length(free) && throw(ArgumentError(
        "$(join(rest, ", ")) vary between the lines, more than color, linestyle and marker " *
        "can tell apart: put one on col, or fix it with at"))
    return [_style(a, k, c) for (k, c) in [channels; free[eachindex(rest)] .=> rest]]
end

function _style(a, channel, column)
    levels = unique(getproperty.(a.rows, column))
    column === :quantity || sort!(levels)
    choices = _choices(Val(channel), column, length(levels))
    length(choices) < length(levels) && throw(ArgumentError(
        "$column has $(length(levels)) values and the look has $(length(choices)) to tell them " *
        "apart by $channel: put $column on color, which shades a number, or on col"))
    return (; channel, column, levels, values=choices[eachindex(levels)])
end

_choices(::Val{:linestyle}, _, _) = look().linestyles
_choices(::Val{:marker}, _, _) = look().markers
_choices(::Val{:color}, column, n) = column === :quantity ? look().palette : _ramp(n)

"""
    _lines(answer, rows, styles, x, y, plain) -> Vector{NamedTuple}

The rows as lines, one for each combination of the styles' levels, in the units of the axes. A
line breaks, with a `NaN`, at a case with no result, where `failed` is true, and at a `Required`
that is `:mixed`. With `plain`, cases with no result are left out as if they were not swept.
"""
function _lines(a, rows, styles, x, y, plain)
    plain && (rows = filter(!_failed, rows))
    columns = Tuple(s.column for s in styles)
    line_of(r) = NamedTuple{columns}(r)
    alone = allequal(line_of(r) for r in a.rows)
    marked = a isa Required || a isa Profile && alone
    default = (; color=_isbinding(a) ? look().ink : first(look().palette), linestyle=:solid,
             marker=marked ? :circle : nothing)
    return map(unique(line_of.(rows))) do line
        mine = sort(filter(r -> line_of(r) == line, rows); by=r -> r[_x_column(a)])
        style = (; (s.channel => s.values[findfirst(==(line[s.column]), s.levels)]
                    for s in styles)...)
        gaps = plain ? Float64[] : _gaps(a, first(mine))
        at = [getproperty.(mine, _x_column(a)); gaps]
        order = sortperm(at)
        column(c) = [getproperty.(mine, c) .* y.scale; fill(NaN, length(gaps))][order]
        edges = [c => column(c) for c in (:lower, :upper, :inner_lower, :inner_upper)
                 if haskey(first(mine), c)]
        values = column(:value)
        failed = [_failed.(mine);
                  trues(length(gaps))][order]
        a isa Required && (values[[r.safe === :mixed for r in mine]] .= NaN)
        (; default..., style..., rows=mine, first(mine).quantity, x=at[order] .* x.scale,
         y=values, failed, edges...)
    end
end

"""
    _failed(row) -> Bool

Whether a row of a `Required` is one with no case solved.
"""
_failed(row) = get(row, :safe, nothing) === :unsolved

"""
    _gaps(answer, row) -> Vector

Where along the line through `row` a case gave no result. A `Profile` is one case, and a
`Required` has a row for every value it is drawn against.
"""
_gaps(_, _) = Float64[]
function _gaps(a::Collapsed, row)
    x = _x_column(a)
    others(r) = Base.structdiff(_case_columns(r), NamedTuple{(x,)})
    return Float64[m[x] for m in a.missed if others(m) == others(row)]
end

function _lines!(ax, d::DrawnLines; given...)
    layer = _layer(:lines, values(given))
    for l in d.lines
        lines!(ax, l.x, l.y; l.color, l.linestyle, layer...)
        # A point with a gap on either side has no line to show it.
        alone = first.(filter(run -> length(run) == 1, _runs(isfinite.(l.y))))
        shown = isnothing(l.marker) ? alone : eachindex(l.y)
        scatter!(ax, l.x[shown], l.y[shown]; l.color, marker=something(l.marker, :circle),
                 markersize=9)
        _isbinding(d.answer) && scatter!(ax, l.x, l.y; markersize=10,
                                         color=_binder_color.(Ref(d.answer), l.rows))
    end
end

"""
    _bridge!(ax, drawn; linestyle, linewidth, alpha, plain)

Join the solved points on either side of cases with no result by a straight line. A line is not
carried on past its last solved point.
"""
function _bridge!(ax, d::DrawnLines; given...)
    (; linestyle, linewidth, alpha) = _layer(:bridge, values(given))
    for l in d.lines, run in _runs(.!isfinite.(l.y))
        ends = [first(run) - 1, last(run) + 1]
        checkbounds(Bool, l.y, ends) && all(l.failed[run]) || continue
        lines!(ax, l.x[ends], l.y[ends]; color=(l.color, alpha), linestyle, linewidth)
        _note!(d, LineElement(; color=(look().ink, alpha), linestyle, linewidth),
               "across a case\nwith no result")
    end
end

_binder_color(a, row) = _binder_color(a, row.quantity)
_binder_color(a, quantity::Symbol) =
    look().palette[mod1(findfirst(q -> _column(q) === quantity, a.quantities),
                        length(look().palette))]

function _band!(ax, d::DrawnLines; given...)
    d.answer.study.banded || return
    layer = _layer(:band, values(given))
    text = "uncertainty, $(_number(d.answer.sigma))σ"
    for l in d.lines
        known = isfinite.(l.lower) .& isfinite.(l.upper)
        l.lower[known] == l.upper[known] && all(known .| isnan.(l.y)) && continue
        for run in _runs(known)
            x, low, high = l.x[run], l.lower[run], l.upper[run]
            if length(run) == 1
                rangebars!(ax, x, low, high; color=(l.color, layer.alpha), linewidth=8)
                continue
            end
            band!(ax, x, low, high; color=(l.color, layer.alpha))
            layer.split && haskey(l, :inner_lower) &&
                band!(ax, x, l.inner_lower[run], l.inner_upper[run];
                      color=(l.color, layer.inner_alpha))
        end
        _note!(d, PolyElement(; color=(look().ink, layer.alpha)), text)
        all(known .| isnan.(l.y)) ||
            _note!(d, MarkerElement(; marker=:circle, color=look().ink, markersize=9),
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
Keywords for a mark that follows the axis and must not move its limits.
"""
const FOLLOWS = (; xautolimits=false, yautolimits=false)

"""
    _edges(ax) -> (; left, right, bottom, top)

The limits of an axis, as observables.
"""
function _edges(ax)
    low, high = lift(minimum, ax.finallimits), lift(maximum, ax.finallimits)
    return (; left=lift(first, low), right=lift(first, high), bottom=lift(last, low),
            top=lift(last, high))
end

"""
    _limit_lines(drawn, layer, recolored) -> Vector{<:NamedTuple}

The limits a figure of lines shows, `(; limit, y, name, text, color)` each, or one for all when
they agree. Each takes its quantity's color when color tells the quantities apart, unless the layer
was `recolored`.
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

function Studies.limit!(ax, d::DrawnLines; given...)
    layer = _layer(:limit, values(given))
    (; linestyle, linewidth, label, fontsize) = layer
    for (; limit, y, color, text) in _limit_lines(d, layer, haskey(given, :color))
        hlines!(ax, y; color, linestyle, linewidth)
        label === false && continue
        text = label === true ? text : label
        if layer.inline
            side, offset = limit.safe === :above ? (:bottom, (-3, 3)) : (:top, (-3, -3))
            text!(ax, lift(x -> Point2f(x, y), _edges(ax).right); text, color, offset,
                  fontsize, align=(:right, side), FOLLOWS...)
        else
            _note!(d, LineElement(; color, linestyle, linewidth), text)
        end
    end
end
Studies.limit!(_, ::DrawnLines{<:Required}; given...) = (_layer(:limit, values(given)); nothing)

function Studies.shade!(ax, d::DrawnLines; given...)
    layer = _layer(:shade, values(given))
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

function Studies.shade!(ax, d::DrawnLines{<:Required}; given...)
    color = _hatch(_layer(:shade, values(given)))
    (; x, low, high, known) = _clear_region(d)
    (; bottom, top) = _edges(ax)
    under(plot) = _behind!(plot, 10)
    clear = .!isnan.(low)
    # Between two values the edge is a straight line, unless nothing is known to be safe at one.
    for k in eachindex(x)[1:(end - 1)]
        clear[k] && clear[k + 1] && continue
        box = lift((b, t) -> Rect2f(x[k], b, x[k + 1] - x[k], t - b), bottom, top)
        under(poly!(ax, box; color, FOLLOWS...))
    end
    for run in filter(r -> length(r) > 1, _runs(clear))
        level(y) = fill(y, length(run))
        any(isfinite, high[run]) &&
            under(band!(ax, x[run], high[run], lift(level, top); color, FOLLOWS...))
        any(isfinite, low[run]) &&
            under(band!(ax, x[run], lift(level, bottom), low[run]; color, FOLLOWS...))
    end
    _note!(d, PolyElement(; color), _shade_text(d) * (known ? "" : "\nor not known"))
end

_shade_text(d) = all(r -> r.target == _drawn_limit(d.answer, r.quantity).value, d.rows) ?
                 "unsafe" : "past the target"

"""
    _clear_region(drawn) -> (; x, low, high, known)

The values of a `Required`'s parameter known to be safe at each `x`, from `low` to `high`: those
where every quantity was solved and is safe. Both are `NaN` where there are none. The side that
the safe values lie on is infinite when the sweep was solved to its end there. `known` is whether
everything outside the region is known to be unsafe.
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
    first_, last_ = extrema(answer.study.levels[_dimension(answer.study, answer.solve_for)])

    safe_from(r) = r.safe === :above ? max(r.value, r.from) : r.from
    safe_to(r) = r.safe === :below ? min(r.value, r.to) : r.to
    unsafe(r) = r.safe === :nowhere
    regions = map(xs) do x
        here = filter(r -> r[column] == x, rows)
        any(r -> unsafe(r) || r.safe in (:mixed, :unsolved), here) &&
            return (; low=NaN, high=NaN, known=any(unsafe, here))
        low, high = maximum(safe_from, here), minimum(safe_to, here)
        low <= high || return (; low=NaN, high=NaN, known=false)
        known = any(here) do r
            r.safe === :below && r.value == high && low == first_ ||
                r.safe === :above && r.value == low && high == last_
        end
        return (; low, high, known)
    end
    low, high = getproperty.(regions, :low), getproperty.(regions, :high)
    :below in sides && all(l -> isnan(l) || l == first_, low) && replace!(low, first_ => -Inf)
    :above in sides && all(h -> isnan(h) || h == last_, high) && replace!(high, last_ => Inf)
    known = all(r -> r.known, regions)
    return (; x=xs .* d.x.scale, low=low .* d.y.scale, high=high .* d.y.scale, known)
end

"""
    _behind!(plot, depth) -> plot

Put a plot behind the others.
"""
_behind!(plot, depth) = (translate!(plot, 0, 0, -depth); plot)

function Studies.crossings!(ax, d::DrawnLines{<:Union{Profile,Collapsed}}; given...)
    layer = _layer(:crossing, values(given))
    (; linestyle, linewidth, markersize, fontsize) = layer
    (; bottom) = _edges(ax)
    for (; quantity, color, x, y) in d.lines
        limit = _drawn_limit(d.answer, quantity)
        isnothing(limit) && continue
        target = limit.value * d.y.scale
        solved = isfinite.(y)
        for met in crossings(x[solved], y[solved], target)
            lines!(ax, lift(b -> [Point2f(met, b), Point2f(met, target)], bottom); color,
                   linestyle, linewidth, FOLLOWS...)
            # Open where the curve is only known on either side of a case with no result.
            k = searchsortedlast(x, met)
            across = !solved[k] || x[k] < met && !solved[k + 1]
            scatter!(ax, met, target; color=across ? :white : color, markersize,
                     strokecolor=across ? color : :white, strokewidth=1)
            layer.label || continue
            # On the side with more room, so that the number stays inside the axis.
            side, gap = 2met > sum(extrema(x)) ? (:right, -3) : (:left, 3)
            text!(ax, lift(b -> Point2f(met, b), bottom); text=_number(met), color, fontsize,
                  align=(side, :bottom), offset=(gap, 2), FOLLOWS...)
        end
    end
end
Studies.crossings!(_, ::Drawn; _...) = throw(ArgumentError(
    "crossings are marked on a profile, or on a collapsed quantity against one parameter"))

"""
The marker and the legend text of a limit a curve does not pass: by the side it is heading to the
limit on, or when that is neither, by what it is `safe`.
"""
const UNMET = (; below=(:dtriangle, "limit met below\nthe solved range"),
               above=(:utriangle, "limit met above\nthe solved range"),
               everywhere=(:circle, "safe at every\nsolved value"),
               nowhere=(:xcross, "unsafe at every\nsolved value"),
               unknown=(:circle, "target not met"))

function Studies.unmet!(ax, d::DrawnLines{<:Required}; given...)
    (; markersize, strokewidth) = _layer(:unmet, values(given))
    x(r) = r[_x_column(d.answer)] * d.x.scale
    function mark!(l, r, y, marker, text; larger=0)
        style = (; marker, color=:white, strokewidth, markersize=markersize + 8larger)
        strokecolor = _isbinding(d.answer) ? _binder_color(d.answer, r) : l.color
        scatter!(ax, fill(x(r), length(y)), y .* d.y.scale; strokecolor, style...)
        _note!(d, MarkerElement(; strokecolor=look().ink, style..., markersize), text)
    end
    unmet = [(l, r) for l in d.lines for r in l.rows if isnan(r.value) && r.safe !== :unsolved]
    spot((_, r)) = (x(r), r.beyond === :below ? r.from : r.to)
    for (k, (l, r)) in enumerate(unmet)
        # Marks at one place are drawn around each other, so that each can be seen.
        larger = count(other -> spot(other) == spot((l, r)), unmet[(k + 1):end])
        mark!(l, r, [last(spot((l, r)))], UNMET[r.beyond === :none ? r.safe : r.beyond]...;
              larger)
    end
    for l in d.lines, r in l.rows
        r.safe === :mixed && mark!(l, r, r.crossings, :diamond, "limit met\nmore than once")
        r.across_hole && r.safe !== :mixed &&
            mark!(l, r, [r.value], :circle, "read across a case\nwith no result")
    end
end
Studies.unmet!(_, ::Drawn; given...) = (_layer(:unmet, values(given)); nothing)

function _told_apart(drawn::Tuple{DrawnLines,Vararg{DrawnLines}})
    (; answer, styles) = first(drawn)
    blocks = [_style_block(answer, s) for s in styles]
    _isbinding(answer) || return blocks
    names = unique(r.quantity for d in drawn for r in d.rows)
    return [blocks; (; title="binding", texts=[_result_label(answer, q).text for q in names],
                     elements=[MarkerElement(; color=_binder_color(answer, q), marker=:circle,
                                             markersize=10) for q in names])]
end

function _style_block(a, (; channel, column, levels, values))
    ink = look().ink
    elements = map(values) do v
        channel === :marker ? MarkerElement(; color=ink, marker=v, markersize=9) :
        LineElement(; (; color=ink, linewidth=2.4, (channel => v,)...)...)
    end
    column === :quantity && return (; title="", elements,
                                    texts=[_result_label(a, q).text for q in levels])
    label = _label(a.study, only(filter(p -> _column(p) === column, a.study.parameters)))
    return (; title=_axis_text(label), elements, texts=_as_given.(levels .* label.scale))
end
