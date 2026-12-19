"""
The size of text the look's widths, marker sizes and gaps are for. A figure whose text is of
another size draws them larger or smaller by the ratio.
"""
const BASE_FONTSIZE = 13

"""
The look every figure starts from, which [`look!`](@ref STREAM.Studies.look!) changes: one entry
per layer, and the colors, styles and sizes they share. The colors follow Python's
`stream.viz`.
"""
const LOOK = Ref{NamedTuple}((;
    palette=["#2980b9", "#1abc9c", "#e67e22", "#8e44ad", "#7f8c8d", "#2c3e50"],
    ramp=Reverse(:viridis),
    ink="#2c3e50",
    # No plain dash or dot, which the limits and the bridges draw. The long dash is 8 line
    # widths with gaps of 3, where a limit's dash is 3.
    linestyles=[:solid, Makie.Linestyle([0.0, 8.0, 11.0]), :dashdot, :dashdotdot],
    color_linestyles=[:solid, Makie.Linestyle([0.0, 8.0, 11.0]), :dashdot, :dashdotdot],
    markers=[:circle, :rect, :utriangle, :diamond, :dtriangle, :cross],
    size=(; lines=(480, 300), field=(360, 360), panel=(320, 200)),
    figure=(; fontsize=BASE_FONTSIZE),
    axis=(; topspinevisible=false, rightspinevisible=false, xgridcolor=(:gray, 0.25),
          ygridcolor=(:gray, 0.25), titlefont=:regular, spinewidth=1.0, xtickwidth=1.0,
          ytickwidth=1.0, xticksize=5.0, yticksize=5.0, xgridwidth=1.0, ygridwidth=1.0),
    lines=(; linewidth=2.4, markersize=9),
    bridge=(; linestyle=:dot, linewidth=1.8, alpha=0.7, plain=false),
    band=(; alpha=0.18, inner_alpha=0.35, split=false, barwidth=8),
    limit=(; color="#e67e22", linestyle=:dash, linewidth=2.1, label=true, inline=false,
           fontsize=nothing),
    shade=(; color="#e67e22", alpha=0.07, hatch=true, spacing=12, linewidth=1.0,
           hatch_alpha=0.5),
    crossing=(; linestyle=:dash, linewidth=1.6, markersize=9, strokewidth=1.0, label=false,
              fontsize=nothing),
    unmet=(; markersize=12, strokewidth=1.6),
    across_hole=(; markersize=12, strokewidth=1.6),
    holes=(; color=("#7f8c8d", 0.22), marker=nothing, markersize=10),
    contour=(; levels=12),
    cells=(; strokewidth=0),
    colorbar=(; size=12, spinewidth=1.0, tickwidth=1.0, ticksize=5.0),
    legend=(; position=nothing, framevisible=false, titlefont=:regular, titlehalign=:left,
            gridshalign=:left, rowgap=1, colgap=16, patchlabelgap=5, titlegap=8, groupgap=16,
            patchsize=(32, 14)),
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

"""
    _changed(name, known, new) -> entry

The entry `name` of the look once `new` changes it: a `NamedTuple` is merged into the one
`known`, and anything else replaces it.

# Throws
- `ArgumentError`: for a keyword the entry does not have, unless it goes on to Makie, or for
  something other than a `NamedTuple` given to an entry that is one
"""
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
The keywords of an entry of the look that are a width, a size or a gap, which
[`_layer`](@ref) and [`study_theme`](@ref STREAM.Studies.study_theme) scale with the figure's
text.
"""
const SIZES = (:linewidth, :markersize, :strokewidth, :barwidth, :spacing, :patchsize, :rowgap,
               :colgap, :patchlabelgap, :titlegap, :groupgap, :spinewidth, :xtickwidth,
               :ytickwidth, :xticksize, :yticksize, :xgridwidth, :ygridwidth, :size,
               :tickwidth, :ticksize)

"""
    _scale(ax_or_scene) -> Real

The size of a figure's text over [`BASE_FONTSIZE`](@ref), by which its widths, sizes and
gaps are multiplied.
"""
_scale(ax::Axis) = _scale(ax.scene)
_scale(scene::Scene) = Makie.theme(scene, :fontsize)[] / BASE_FONTSIZE

"""
    _layer(name, given, scale) -> NamedTuple or nothing

What to draw a layer with: its entry in the look for `true`, that entry with changes for a
`NamedTuple`, and `nothing` for `false`. The entry's widths, sizes and gaps, those named in
[`SIZES`](@ref), are multiplied by `scale`; those `given` are taken as they are.
"""
_layer(name, given::Bool, scale) = given ? _scaled(look()[name], scale) : nothing
_layer(name, given, scale) = _changed(name, _scaled(look()[name], scale), given)

"""
    _scaled(entry, scale) -> NamedTuple

An entry of the look with its widths, sizes and gaps multiplied by `scale`.
"""
_scaled(entry, scale) =
    merge(entry, (; (k => scale .* entry[k] for k in SIZES if haskey(entry, k))...))

# The axis, legend and color bar entries of the look, as a theme, with their sizes scaled to
# the text. `position` is not a Legend attribute.
function Studies.study_theme(; fontsize=get(look().figure, :fontsize, BASE_FONTSIZE))
    (; ink, axis, legend, colorbar) = look()
    scale = fontsize / BASE_FONTSIZE
    return Theme(;
        fontsize,
        Axis=(; xlabelcolor=ink, ylabelcolor=ink, titlecolor=ink, _scaled(axis, scale)...),
        Legend=Base.structdiff(_scaled(legend, scale), (; position=0)),
        Colorbar=_scaled(colorbar, scale),
    )
end

"""
    _fontsize(ax, layer) -> Real

The size of a layer's text: its `fontsize`, or with `nothing` that of the figure's text.
"""
_fontsize(ax, layer) = something(layer.fontsize, Makie.theme(ax.scene, :fontsize)[])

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
    return Makie.Pattern('/'; width=linewidth, tilesize=round.(Int, (spacing, spacing)),
                         linecolor=(color, hatch_alpha), backgroundcolor=(color, alpha))
end
