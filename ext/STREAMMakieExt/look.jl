# The colors follow Python's stream.viz.
const LOOK = Ref{NamedTuple}((;
    palette=["#2980b9", "#1abc9c", "#e67e22", "#8e44ad", "#7f8c8d", "#2c3e50"],
    ramp=Reverse(:viridis),
    ink="#2c3e50",
    linestyles=[:solid, :dash, :dot, :dashdot],
    markers=[:circle, :rect, :utriangle, :diamond, :dtriangle, :cross],
    size=(; lines=(720, 420), field=(520, 520), panel=(400, 400)),
    figure=(;),
    axis=(; topspinevisible=false, rightspinevisible=false, xgridcolor=(:gray, 0.25),
          ygridcolor=(:gray, 0.25), titlefont=:regular, titlesize=13),
    lines=(; linewidth=2.4),
    bridge=(; linestyle=:dot, linewidth=1.8, alpha=0.7, plain=false),
    band=(; alpha=0.18, inner_alpha=0.35, split=false),
    limit=(; color="#e67e22", linestyle=:dash, linewidth=2.1, label=true, inline=false,
           fontsize=12),
    shade=(; color="#e67e22", alpha=0.07, hatch=true, spacing=12, linewidth=1.0,
           hatch_alpha=0.5),
    crossing=(; linestyle=:dash, linewidth=1.6, markersize=9, label=true, fontsize=11),
    unmet=(; markersize=12, strokewidth=1.6),
    holes=(; color=("#7f8c8d", 0.22), marker=nothing, markersize=10),
    contour=(; levels=12),
    cells=(; strokewidth=0),
    colorbar=(;),
    legend=(; position=:right, framevisible=false, titlefont=:regular, titlehalign=:left,
            labelsize=12.5, titlesize=12.5, rowgap=1, patchsize=(22, 14)),
))

"""
The entries whose keywords go on to Makie, so that any attribute Makie knows is accepted.
"""
const PASSED_ON = (:figure, :axis, :lines, :contour, :cells, :colorbar, :legend)

Studies.look() = LOOK[]

function Studies.look!(; changes...)
    for (name, new) in pairs(changes)
        haskey(look(), name) || throw(ArgumentError(
            "the look has no $name; it has $(join(keys(look()), ", "))"))
        LOOK[] = merge(look(), NamedTuple{(name,)}((_changed(name, look()[name], new),)))
    end
end

_changed(_, _, new) = new
_changed(name, ::NamedTuple, new) =
    throw(ArgumentError("$name takes a NamedTuple of changes, not $(repr(new))"))
function _changed(name, known::NamedTuple, new::NamedTuple)
    unknown = setdiff(keys(new), keys(known))
    name in PASSED_ON || isempty(unknown) || throw(ArgumentError(
        "$name has no $(join(unknown, ", ")); it takes $(join(keys(known), ", "))"))
    return merge(known, new)
end

"""
    _layer(name, given) -> NamedTuple or nothing

What to draw a layer with: its entry in the look for `true`, that entry with changes for a
`NamedTuple`, and `nothing` for `false`.
"""
_layer(name, given::Bool) = given ? look()[name] : nothing
_layer(name, given) = _changed(name, look()[name], given)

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

_nothing_to_shade() = throw(ArgumentError(
    "nothing drawn has a limit, so there is no unsafe side to shade: declare one in the " *
    "sweep, for a result with no label of its own"))

"""
    _add!(layer!, ax, drawn, given)

Call a layer function as a keyword of `plot` asks: not at all for `false`, or with the changes
`given`.
"""
_add!(layer!, ax, drawn, given::Bool) = given && layer!(ax, drawn)
_add!(layer!, ax, drawn, given::NamedTuple) = layer!(ax, drawn; given...)
_add!(_, _, _, given) = throw(ArgumentError(
    "a layer takes false, true or a NamedTuple of changes, not $(repr(given))"))

function Studies.study_theme()
    (; ink, axis, legend) = look()
    return Theme(;
        Axis=(; xlabelcolor=ink, ylabelcolor=ink, titlecolor=ink, axis...),
        Legend=Base.structdiff(legend, (; position=0)),
    )
end

"""
    _ramp(n) -> Vector

Colors for `n` values of a parameter in order, without the pale end of the look's `ramp`.
"""
function _ramp(n)
    colors = Makie.to_colormap(look().ramp)
    return [colors[round(Int, 1 + t * (length(colors) - 1))]
            for t in (n == 1 ? [0.95] : range(0.25, 0.95, n))]
end

"""
    _hatch(layer) -> color or pattern

The fill of the `shade` layer.
"""
function _hatch(layer)
    (; color, alpha, hatch, spacing, linewidth, hatch_alpha) = layer
    hatch || return (color, alpha)
    return Makie.Pattern('/'; width=linewidth, tilesize=(spacing, spacing),
                         linecolor=(color, hatch_alpha), backgroundcolor=(color, alpha))
end

_axis_text(l::Label) = isempty(l.unit) ? l.text : "$(l.text) [$(l.unit)]"
