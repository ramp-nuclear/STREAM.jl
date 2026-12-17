"""
    DrawnMap

The filled contours of a `Collapsed` over two parameters in one axis, `body`, and the grid
they are drawn on, in the units of the axes and of `value`.
"""
struct DrawnMap{A<:AbstractAnswer} <: Drawn
    answer::A
    rows::Vector{NamedTuple}
    x::Vector{Float64}
    y::Vector{Float64}
    z::Matrix{Float64}
    value::Label
    body::Any
    notes::Vector{Pair{Any,String}}
end

"""
    DrawnField

The cells of a `Field` in one axis, `body`, with their `shapes` in the units of the axes and
the indices of those past the limit, `unsafe`.
"""
struct DrawnField{A<:AbstractAnswer} <: Drawn
    answer::A
    rows::Vector{NamedTuple}
    shapes::Vector
    unsafe::Vector{Int}
    value::Label
    body::Any
    notes::Vector{Pair{Any,String}}
end

function _draw_map!(ax, a, rows; contour=true)
    s = a.study
    length(a.quantities) == 1 ||
        throw(ArgumentError("a map shows one quantity: draw each in a figure of its own"))
    across, up = map(p -> s.levels[_dimension(s, p)], a.versus)
    min(length(across), length(up)) > 1 ||
        throw(ArgumentError("a map needs at least two values of each parameter"))
    columns = Tuple(_column.(a.versus))
    allunique(NamedTuple{columns}.(rows)) || throw(ArgumentError(
        "there is more than one case at a point of the map: fix the other parameters with at, " *
        "or put one on col"))
    x, y = _axes(a)
    value = _value_label(a)
    at = Dict(Tuple(r[c] for c in columns) => r.value * value.scale for r in rows)
    z = [get(at, (i, j), NaN) for i in across, j in up]
    finite = filter(isfinite, getproperty.(a.rows, :value)) .* value.scale
    isempty(finite) && throw(ArgumentError("there is nothing to draw: no value is finite"))
    layer = _body_layer(:contour, contour)
    (; levels) = layer
    if levels isa Integer
        # From every panel's rows, so that the panels share their colors. A level's top is not
        # in it, so the last one ends just past the highest value.
        low, high = extrema(finite)
        levels = range(low, low == high ? low + 1 : nextfloat(Float32(high)); length=levels + 1)
    end
    X, Y = across .* x.scale, up .* y.scale
    # An infinite value is drawn past both the finite ones and the limit.
    limit = _drawn_limit(a, _column(only(a.quantities)))
    low, high = extrema(isnothing(limit) ? finite : [finite; limit.value * value.scale])
    z = clamp.(z, low - (high - low) - 1, high + (high - low) + 1)
    outside = any(isinf, getproperty.(a.rows, :value)) ? :auto : nothing
    body = contourf!(ax, X, Y, z; colormap=look().ramp, extendlow=outside, extendhigh=outside,
                     layer..., levels)
    return DrawnMap(a, rows, X, Y, z, value, body, Pair{Any,String}[])
end

function _draw!(ax, a::Field, rows, _; cells=true)
    x, z = _axes(a)
    value = _value_label(a)
    shapes = [Makie.Polygon([Point2f(i * x.scale, k * z.scale) for (i, k) in corners])
              for corners in a.outlines]
    limit = _limit(a.study, only(a.quantities))
    unsafe = isnothing(limit) ? Int[] : findall(r -> !issafe(limit, r.value), rows)
    body = poly!(ax, shapes; color=getproperty.(rows, :value) .* value.scale,
                 colormap=look().ramp, _body_layer(:cells, cells)...)
    return DrawnField(a, rows, shapes, unsafe, value, body, Pair{Any,String}[])
end

"""
    _body_layer(name, given) -> NamedTuple

As [`_layer`](@ref), for the body of a map or a field, which cannot be left out.
"""
_body_layer(name, given) = @something _layer(name, given) throw(ArgumentError(
    "$name is the body of the figure: it takes changes, not false"))

_surface_limit(d::Union{DrawnMap,DrawnField}) =
    _drawn_limit(d.answer, _column(only(d.answer.quantities)))

"""
    _note_limit!(drawn, layer)

Put the limit of a map or a field in the legend.
"""
function _note_limit!(d, layer)
    (; color, linestyle, linewidth, label) = layer
    label === false && return
    quantity = _label(d.answer.study, only(d.answer.quantities)).text
    limit = _surface_limit(d)
    text = label === true ? "$quantity = $(_in_unit(d.value, limit.value; given=true))" : label
    values = filter(!isnan, getproperty.(d.rows, :value))
    beyond = all(v -> issafe(limit, v), values) ? ", met everywhere" :
             !any(v -> issafe(limit, v), values) ? ", met nowhere" : ""
    _note!(d, LineElement(; color, linestyle, linewidth), text * beyond)
end

function Studies.limit!(ax, d::DrawnMap; given...)
    layer = _layer(:limit, values(given))
    (; color, linestyle, linewidth) = layer
    limit = _surface_limit(d)
    isnothing(limit) && return
    isempty(d.rows) && return
    _note_limit!(d, layer)
    target = limit.value * d.value.scale
    any(<=(target), d.z) && any(>=(target), d.z) &&
        contour!(ax, d.x, d.y, d.z; levels=[target], color, linestyle, linewidth)
end

function Studies.limit!(ax, d::DrawnField; given...)
    layer = _layer(:limit, values(given))
    (; color, linestyle, linewidth) = layer
    isnothing(_surface_limit(d)) && return
    _note_limit!(d, layer)
    isempty(d.unsafe) && return
    x, z = _axes(d.answer)
    linesegments!(ax, [Point2f(i * x.scale, k * z.scale)
                       for (i, k) in _boundary(d.answer.outlines[d.unsafe])];
                  color, linestyle, linewidth)
end

"""
    _boundary(outlines) -> Vector

The ends of the edges that belong to one of the cells only: the boundary of the region the
cells cover.
"""
function _boundary(outlines)
    edges = [minmax(corners[k], corners[mod1(k + 1, end)])
             for corners in outlines for k in eachindex(corners)]
    times = Dict{eltype(edges),Int}()
    foreach(e -> times[e] = get(times, e, 0) + 1, edges)
    return [point for e in edges if times[e] == 1 for point in e]
end

function Studies.shade!(ax, d::DrawnMap; given...)
    layer = _layer(:shade, values(given))
    limit = _surface_limit(d)
    isnothing(limit) && _nothing_to_shade()
    target = limit.value * d.value.scale
    low, high = extrema(filter(isfinite, d.z); init=(target, target)) .+ (-1, 1)
    from, to = limit.safe === :above ? (low, target) : (target, high)
    shapes = Makie.Polygon[]
    # The polygons contourf! fills between two levels. It has no pattern fill to ask for.
    Makie.calculate_contourf_polys!(shapes, Float64[], d.x, d.y, d.z, [from], [to])
    _shade_shapes!(ax, d, shapes, layer)
end
function Studies.shade!(ax, d::DrawnField; given...)
    layer = _layer(:shade, values(given))
    isnothing(_surface_limit(d)) && _nothing_to_shade()
    _shade_shapes!(ax, d, d.shapes[d.unsafe], layer)
end

function _shade_shapes!(ax, d, shapes, layer)
    isempty(shapes) && return
    poly!(ax, shapes; color=_hatch(layer))
    _note!(d, PolyElement(; color=_hatch(layer)), "unsafe")
end

function Studies.holes!(ax, d::DrawnMap; given...)
    (; color, marker, markersize) = _layer(:holes, values(given))
    missed = [Point2f(d.x[I[1]], d.y[I[2]]) for I in findall(isnan, d.z)]
    isempty(missed) && return
    blank = [Rect2f(d.x[i], d.y[j], d.x[i + 1] - d.x[i], d.y[j + 1] - d.y[j])
             for i in 1:(length(d.x) - 1), j in 1:(length(d.y) - 1)
             if any(isnan, d.z[i:(i + 1), j:(j + 1)])]
    _behind!(poly!(ax, blank; color), 20)
    isnothing(marker) || scatter!(ax, missed; marker, markersize, color=look().ink)
    _note!(d, PolyElement(; color), "no result")
end
Studies.holes!(_, ::Drawn; given...) = (_layer(:holes, values(given)); nothing)
