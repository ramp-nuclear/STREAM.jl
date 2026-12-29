"""
The size of the text of a figure whose look has a `scale` of 1.
"""
const BASE_FONTSIZE = 13

"""
The look every figure starts from, which [`look!`](@ref STREAM.Studies.look!) changes. The
colors follow Python's `stream.viz`.
"""
const LOOK = Ref{Look}(Look((;
    scale=1.0,
    palette=["#2980b9", "#1abc9c", "#e67e22", "#8e44ad", "#7f8c8d", "#2c3e50"],
    ramp=Reverse(:viridis),
    ink="#2c3e50",
    caution="#e67e22",
    # No plain dash or dot, which the limits and the bridges draw. The long dash is 8 line
    # widths with gaps of 3, where a limit's dash is 3.
    linestyles=[:solid, Makie.Linestyle([0.0, 8.0, 11.0]), :dashdot, :dashdotdot],
    color_linestyles=[:solid, Makie.Linestyle([0.0, 8.0, 11.0]), :dashdot, :dashdotdot],
    markers=[:circle, :rect, :utriangle, :diamond, :dtriangle, :cross],
    size=(; lines=(480, 300), field=(360, 360), panel=(320, 200)),
    figure=(;),
    axis=(; topspinevisible=false, rightspinevisible=false, xgridcolor=(:gray, 0.25),
          ygridcolor=(:gray, 0.25), titlefont=:regular, spinewidth=1.0, xtickwidth=1.0,
          ytickwidth=1.0, xticksize=5.0, yticksize=5.0, xgridwidth=1.0, ygridwidth=1.0),
    lines=(; linewidth=2.4, markersize=9, visible=true),
    bridge=(; linestyle=:dot, linewidth=1.8, alpha=0.7, plain=false, visible=true),
    band=(; alpha=0.18, inner_alpha=0.35, split=false, barwidth=8, visible=true),
    limit=(; color=Makie.automatic, linestyle=:dash, linewidth=2.1, label=true, inline=false,
           fontsize=nothing, visible=true),
    shade=(; color=Makie.automatic, alpha=0.07, hatch=true, spacing=12, linewidth=1.0,
           hatch_alpha=0.5, visible=false),
    crossing=(; linestyle=:dash, linewidth=1.6, markersize=9, strokewidth=1.0, label=false,
              fontsize=nothing, visible=Makie.automatic),
    unmet=(; markersize=12, strokewidth=1.6, visible=true),
    across_hole=(; markersize=12, strokewidth=1.6, visible=false),
    holes=(; color=("#7f8c8d", 0.22), marker=nothing, markersize=10, visible=true),
    contour=(; levels=12, visible=true),
    cells=(; strokewidth=0, visible=true),
    colorbar=(; size=12, spinewidth=1.0, tickwidth=1.0, ticksize=5.0, visible=true),
    legend=(; position=nothing, framevisible=false, titlefont=:regular, titlehalign=:left,
            gridshalign=:left, rowgap=1, colgap=16, patchlabelgap=5, titlegap=8, groupgap=16,
            patchsize=(32, 14), visible=true),
)))

"""
The entries whose keywords go on to Makie, so that any attribute Makie knows is accepted.
"""
const PASSED_ON = (:figure, :axis, :lines, :contour, :cells, :colorbar, :legend)

Studies.look() = LOOK[]

Studies.look!(look::Look) = LOOK[] = look
Studies.look!(; changes...) = look!(Look(; changes...))

Studies.Look(; changes...) = Look(look(); changes...)
function Studies.Look(look::Look; changes...)
    entries = getfield(look, :entries)
    unknown = setdiff(keys(changes), keys(entries))
    isempty(unknown) || throw(ArgumentError(
        "the look has no $(join(unknown, ", ")); it has $(join(keys(entries), ", "))"))
    return Look(merge(entries, NamedTuple{keys(changes)}(
        [_changed(name, entries[name], new) for (name, new) in pairs(changes)])))
end

"""
    _changed(name, known, new) -> entry

The entry `name` of the look once `new` changes it. A `NamedTuple` is merged into the one
`known`, and anything else replaces it. A layer, an entry with a `visible` keyword, is also
shown by a `NamedTuple` of changes, and takes `true` or `false` for its `visible` alone.

# Throws
- `ArgumentError`: for a keyword the entry does not have, unless it goes on to Makie, or for
  something an entry that is a `NamedTuple` cannot take
"""
_changed(_, _, new) = new
function _changed(name, known::NamedTuple, new)
    layer = haskey(known, :visible)
    new isa Bool && layer && return merge(known, (; visible=new))
    throw(ArgumentError("$name takes $(layer ? "true, false or " : "")a NamedTuple of " *
                        "changes, not $(repr(new))"))
end
function _changed(name, known::NamedTuple, new::NamedTuple)
    unknown = setdiff(keys(new), keys(known))
    name in PASSED_ON || isempty(unknown) || throw(ArgumentError(
        "$name has no $(join(unknown, ", ")); it takes $(join(keys(known), ", "))"))
    return merge(known, haskey(known, :visible) ? (; visible=true) : (;), new)
end

"""
The keywords of an entry of the look that are a width, a size or a gap, which the look's
`scale` multiplies.
"""
const SIZES = (:fontsize, :linewidth, :markersize, :strokewidth, :barwidth, :spacing, :patchsize, :rowgap,
               :colgap, :patchlabelgap, :titlegap, :groupgap, :spinewidth, :xtickwidth,
               :ytickwidth, :xticksize, :yticksize, :xgridwidth, :ygridwidth, :size,
               :tickwidth, :ticksize)

"""
    _settings(look, name; given...) -> NamedTuple

What to draw with for the entry `name` of the look: the entry with the changes `given`, its
widths, sizes and gaps, those named in [`SIZES`](@ref), multiplied by the look's `scale`. A
size of `nothing` stays so.
"""
function _settings(look, name; given...)
    entry = _changed(name, getproperty(look, name), values(given))
    sized = filter(k -> !isnothing(get(entry, k, nothing)), SIZES)
    scaled = NamedTuple{sized}(map(k -> look.scale .* entry[k], sized))
    return Base.structdiff(merge(entry, scaled), (; visible=true))
end

"""
    _shown(answer, visible) -> Bool

Whether a layer is drawn on the figure of an answer, from its `visible`. With `automatic`, as
the look has it for `crossing`, it is drawn on a `Collapsed`.
"""
_shown(_, visible::Bool) = visible
_shown(a, ::Makie.Automatic) = a isa Collapsed

"""
    _caution(look, layer) -> color

The color of a `limit` or `shade` layer: its own, or with `automatic` the look's `caution`.
"""
_caution(look, layer) = layer.color === Makie.automatic ? look.caution : layer.color

Studies.study_theme() = study_theme(look())
# `position` is not an attribute of a Legend.
function Studies.study_theme(look::Look)
    (; ink, scale) = look
    return Theme(;
        fontsize=get(look.figure, :fontsize, scale * BASE_FONTSIZE),
        Axis=(; xlabelcolor=ink, ylabelcolor=ink, titlecolor=ink, _settings(look, :axis)...),
        Legend=Base.structdiff(_settings(look, :legend), (; position=0)),
        Colorbar=_settings(look, :colorbar),
    )
end

"""
    _fontsize(ax, layer) -> Real

The size of a layer's text: its `fontsize`, or with `nothing` that of the figure's text.
"""
_fontsize(ax, layer) = something(layer.fontsize, Makie.theme(ax.scene, :fontsize)[])

"""
    _ramp(look, n) -> Vector

Colors for `n` values of a parameter in order, without the pale end of the look's `ramp`.
"""
function _ramp(look, n)
    colors = Makie.to_colormap(look.ramp)
    return [colors[round(Int, 1 + t * (length(colors) - 1))]
            for t in (n == 1 ? [0.95] : range(0.25, 0.95, n))]
end

"""
    _hatch(look, layer) -> color or pattern

The fill of the `shade` layer.
"""
function _hatch(look, layer)
    (; alpha, hatch, spacing, linewidth, hatch_alpha) = layer
    color = _caution(look, layer)
    hatch || return (color, alpha)
    return Makie.Pattern('/'; width=linewidth, tilesize=round.(Int, (spacing, spacing)),
                         linecolor=(color, hatch_alpha), backgroundcolor=(color, alpha))
end
