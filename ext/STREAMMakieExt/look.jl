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
    caution="#e67e22",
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
[`Look`](@ref) and [`study_theme`](@ref STREAM.Studies.study_theme) scale with the figure's
text.
"""
const SIZES = (:linewidth, :markersize, :strokewidth, :barwidth, :spacing, :patchsize, :rowgap,
               :colgap, :patchlabelgap, :titlegap, :groupgap, :spinewidth, :xtickwidth,
               :ytickwidth, :xticksize, :yticksize, :xgridwidth, :ygridwidth, :size,
               :tickwidth, :ticksize)

"""
The entries of the look that hold sizes of the figure and not of what is drawn in it, so they
do not scale with the figure's text.
"""
const UNSCALED = (:size, :figure)

"""
    Look(scale; changes...)
    Look(look; changes...)

The look of one figure: the entries of [`look`](@ref STREAM.Studies.look) with their widths,
sizes and gaps, those named in [`SIZES`](@ref), multiplied by `scale`, which it keeps as an
entry of its own, and then with `changes`. `plot` makes one from its keywords and every layer
reads its settings from it, as `look.limit.linewidth`.

Each of `changes` names an entry, as the keywords of [`look!`](@ref STREAM.Studies.look!) do. A
layer also takes `true` to be drawn and `false` to be left out, and is drawn when it is given a
`NamedTuple` of changes. A width or a size among the changes is taken as given.

# Throws
- `ArgumentError`: for an entry the look does not have, or a keyword its layer does not take
"""
struct Look{E<:NamedTuple}
    entries::E
end
function Look(scale::Real; changes...)
    scaled(name, entry) = name in UNSCALED ? entry : _scaled(entry, scale)
    return Look(Look(merge((; scale), NamedTuple{keys(LOOK[])}(scaled.(keys(LOOK[]),
                                                                      values(LOOK[])))));
                changes...)
end
function Look(look::Look; changes...)
    entries = getfield(look, :entries)
    return Look(_with(entries, (; (name => _asked(get(entries, name, nothing), new)
                                   for (name, new) in pairs(changes))...)))
end

Base.getproperty(look::Look, name::Symbol) = getproperty(getfield(look, :entries), name)

"""
    _with(entries, changes) -> NamedTuple

The entries of a look once each of `changes` has changed the entry it names, as
[`_changed`](@ref) says.
"""
function _with(entries, changes)
    unknown = setdiff(keys(changes), keys(entries))
    isempty(unknown) || throw(ArgumentError(
        "the look has no $(join(unknown, ", ")); it has $(join(keys(entries), ", "))"))
    return merge(entries, NamedTuple{keys(changes)}(
        [_changed(name, entries[name], new) for (name, new) in pairs(changes)]))
end

"""
    _asked(entry, given) -> changes

What a keyword of `plot` asks of the entry it names. Of a layer, an entry with a `visible`
keyword, `true` and `false` ask that it is drawn or left out, and a `NamedTuple` of changes
that it is drawn with them.
"""
_asked(_, given) = given
_asked(entry::NamedTuple, given::Bool) = haskey(entry, :visible) ? (; visible=given) : given
_asked(entry::NamedTuple, given::NamedTuple) =
    haskey(entry, :visible) ? (; visible=true, given...) : given

"""
    _settings(look, name; given...) -> NamedTuple

What to draw the layer `name` with: its entry in the look, with the changes `given`.
"""
_settings(look, name; given...) =
    Base.structdiff(_changed(name, getproperty(look, name), values(given)), (; visible=true))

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

"""
    _scale(ax) -> Real

The size of the text of an axis's figure over [`BASE_FONTSIZE`](@ref).
"""
_scale(ax::Axis) = Makie.theme(ax.scene, :fontsize)[] / BASE_FONTSIZE

"""
    _scaled(entry, scale) -> entry

An entry of the look with its widths, sizes and gaps multiplied by `scale`.
"""
_scaled(entry, _) = entry
_scaled(entry::NamedTuple, scale) =
    merge(entry, (; (k => scale .* entry[k] for k in SIZES if haskey(entry, k))...))

# The axis, legend and color bar entries of the look, as a theme, with their sizes scaled to
# the text. `position` and `visible` are not attributes of a Legend or a Colorbar.
function Studies.study_theme(; fontsize=get(look().figure, :fontsize, BASE_FONTSIZE))
    (; ink, axis, legend, colorbar) = look()
    scale = fontsize / BASE_FONTSIZE
    return Theme(;
        fontsize,
        Axis=(; xlabelcolor=ink, ylabelcolor=ink, titlecolor=ink, _scaled(axis, scale)...),
        Legend=Base.structdiff(_scaled(legend, scale), (; position=0, visible=true)),
        Colorbar=Base.structdiff(_scaled(colorbar, scale), (; visible=true)),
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
