"""
    _rebin_1d(v, src_edges, tgt_edges, conserve) -> Vector{Float64}

Rebin a piecewise-constant 1D field from `src_edges` (length `n_in+1`, increasing) onto
`tgt_edges` (length `n_out+1`).

The shared core behind both public rebin functions. `conserve=:sum` keeps the integral over each
target cell (extensive); `conserve=:mean` keeps the area-weighted value (intensive). They differ
only in whether each overlap is divided by the source-cell or the target-cell width.
"""
function _rebin_1d(
    v::AbstractVector{<:Real},
    src_edges::AbstractVector{<:Real},
    tgt_edges::AbstractVector{<:Real},
    conserve::Symbol,
)
    # Identical grids are the identity; return the values unchanged (also avoids
    # a 1-ULP drift from overlap/width not being bit-exactly 1).
    src_edges == tgt_edges && return Float64.(v)
    # Rows are source cells and columns target cells.
    tgt_lo, tgt_hi = permutedims(tgt_edges[1:(end - 1)]), permutedims(tgt_edges[2:end])
    overlap = min.(src_edges[2:end], tgt_hi) .- max.(src_edges[1:(end - 1)], tgt_lo)
    width = conserve === :sum ? diff(src_edges) : tgt_hi .- tgt_lo
    # Cells that do not overlap add nothing, not even a NaN from v.
    share = ifelse.(overlap .> 0, v .* overlap ./ width, 0.0)
    return vec(sum(share; dims=1))
end

"""
    _uniform_edges(n) -> Vector{Float64}

The edges of `n` equal cells tiling `[0, 1]`.
"""
_uniform_edges(n::Integer) = collect(range(0.0, 1.0; length = n + 1))

"""
    _rebin_2d(M, (nz_out, nx_out), conserve) -> Matrix{Float64}

Rebin `M` along z, its columns, then along x, its rows, each pass the 1D core on uniform
edges.
"""
function _rebin_2d(M::AbstractMatrix{<:Real}, target_shape::Tuple{Integer,Integer}, conserve::Symbol)
    (nz_in, nx_in), (nz_out, nx_out) = size(M), target_shape
    rebin(v, n_in, n_out) = _rebin_1d(v, _uniform_edges(n_in), _uniform_edges(n_out), conserve)
    along_z = mapslices(c -> rebin(c, nz_in, nz_out), M; dims=1)
    return mapslices(r -> rebin(r, nx_in, nx_out), along_z; dims=2)
end

"""
    rebin_extensive(v, n_out) -> Vector{Float64}
    rebin_extensive(v, src_edges, tgt_edges) -> Vector{Float64}
    rebin_extensive(M, (nz_out, nx_out)) -> Matrix{Float64}

Resample an **extensive** quantity (an amount per cell, such as power or mass) onto a new
grid, preserving the total: `sum(out) == sum(v)`.

Extensive means the value scales with cell size, so splitting one cell into two halves the
value and merging two cells adds them.

The `(v, n_out)` and `(M, target_shape)` forms assume source and target cells uniformly tile
the same domain. The `(v, src_edges, tgt_edges)` form takes explicit cell boundaries
(`length(v)+1` and `n_out+1` increasing values), which may be non-uniform. The 2D form is
separable: it rebins along z, then x.

Inputs are trusted: nothing checks their sign, finiteness, normalization or shape.

# Arguments
- `v`, `M`: the per-cell amounts
- `n_out`, `(nz_out, nx_out)`: the target cell counts
- `src_edges`, `tgt_edges`: source and target cell boundaries

# Returns
The amounts on the target grid.

# Examples
```jldoctest
julia> Utilities.rebin_extensive([10.0], 2)
2-element Vector{Float64}:
 5.0
 5.0
```
"""
rebin_extensive(v::AbstractVector{<:Real}, n_out::Integer) =
    _rebin_1d(v, _uniform_edges(length(v)), _uniform_edges(n_out), :sum)

rebin_extensive(
    v::AbstractVector{<:Real},
    src_edges::AbstractVector{<:Real},
    tgt_edges::AbstractVector{<:Real},
) = _rebin_1d(v, src_edges, tgt_edges, :sum)

rebin_extensive(M::AbstractMatrix{<:Real}, target_shape::Tuple{Integer,Integer}) =
    _rebin_2d(M, target_shape, :sum)

"""
    rebin_intensive(v, n_target) -> Vector{Float64}
    rebin_intensive(v, src_edges, tgt_edges) -> Vector{Float64}
    rebin_intensive(M, (nz_out, nx_out)) -> Matrix{Float64}

Resample an **intensive** quantity (a per-cell value, such as temperature or heat flux) onto
a new grid, preserving the value rather than the total.

Intensive means the value does not depend on cell size, so splitting one cell into two copies
the value and merging two cells averages them. A constant field stays constant under any
regrid. Each target cell ends up holding the area-weighted average of the source values it
covers.

The forms are those of [`rebin_extensive`](@ref), and inputs are not validated either.

# Arguments
- `v`, `M`: the per-cell values
- `n_target`, `(nz_out, nx_out)`: the target cell counts
- `src_edges`, `tgt_edges`: source and target cell boundaries

# Returns
The values on the target grid.

# Examples
```jldoctest
julia> Utilities.rebin_intensive([3.0, 7.0], 1)
1-element Vector{Float64}:
 5.0
```
"""
rebin_intensive(v::AbstractVector{<:Real}, n_target::Integer) =
    _rebin_1d(v, _uniform_edges(length(v)), _uniform_edges(n_target), :mean)

rebin_intensive(
    v::AbstractVector{<:Real},
    src_edges::AbstractVector{<:Real},
    tgt_edges::AbstractVector{<:Real},
) = _rebin_1d(v, src_edges, tgt_edges, :mean)

rebin_intensive(M::AbstractMatrix{<:Real}, target_shape::Tuple{Integer,Integer}) =
    _rebin_2d(M, target_shape, :mean)

"""
    _peaking_angle(ppf) -> Float64

The angle `h` with `h/sin(h) = ppf`, found by bisection on `[0, π/2]`.

`sin(h)/h` falls monotonically from 1 to `2/π` over that interval, so any `ppf` the caller is
allowed to pass is bracketed by construction and bisection cannot miss it. It is solved once
per profile, which does not pay for a root-finding dependency.
"""
function _peaking_angle(ppf)
    ppf == 1 && return 0.0
    lo, hi = 0.0, π / 2
    while hi - lo > eps(hi)
        mid = (lo + hi) / 2
        sin(mid) / mid > 1 / ppf ? (lo = mid) : (hi = mid)
    end
    return (lo + hi) / 2
end

"""
    cosine_shape(x, ppf=π/2; xmax=nothing) -> Vector{Float64}

A cosine power profile over cells with boundaries `x`, integrated over each cell and
normalised so the shares sum to 1.

The profile is `cos(π(x - xmax)/L)`. The extrapolated length `L` is set by the power peaking
factor `ppf`, the ratio of the profile's peak to its mean over `x`: with `ℓ` the span of `x`
and `h = πℓ/(2L)`, that ratio is `h/sin(h)`, solved here for `h`. The peak sits in the
middle of `x` unless `xmax` moves it, as for a partially inserted control rod.

Integrating each cell rather than sampling its centre keeps the total right on a coarse or
graded mesh.

# Arguments
- `x`: increasing cell boundaries, `length(x) = ncells + 1` [m]
- `ppf`: power peaking factor in `[1, π/2]`. `1` is flat, and `π/2` is a cosine reaching
  zero exactly at the ends.

# Keywords
- `xmax`: where the cosine peaks, the middle of `x` by default

# Returns
`Vector{Float64}` of length `length(x) - 1`, one share per cell.

# Throws
- `ArgumentError`: if `ppf` is outside `[1, π/2]`

# Examples
Four equal cells with a peaking factor of 1.4: the middle cells take the larger shares, and
the shares sum to 1.
```jldoctest
julia> s = Utilities.cosine_shape(range(0.0, 0.6; length=5), 1.4);

julia> round.(s; digits=4), sum(s) ≈ 1
([0.1768, 0.3232, 0.3232, 0.1768], true)
```
"""
function cosine_shape(x, ppf=π / 2; xmax=nothing)
    1 <= ppf <= π / 2 || throw(ArgumentError("ppf must be in [1, π/2], got $ppf"))
    span = last(x) - first(x)
    mid = xmax === nothing ? (first(x) + last(x)) / 2 : xmax
    h = _peaking_angle(ppf)
    # Flat is the h -> 0 limit of the expression below, which divides by zero there.
    iszero(h) && return diff(collect(Float64, x)) ./ span
    a = 2h / span
    b = ppf / span
    return (b / a) .* diff(sin.(a .* (x .- mid)))
end

"""
    x_boundaries(clad_N, fuel_N, clad_w, meat_w) -> Vector

Cell boundaries across a clad plate, starting at zero: `clad_N` equal cells over each cladding
layer of width `clad_w`, and `fuel_N` equal cells over the meat of width `meat_w` between them.
With `clad_N = 0` the plate is meat alone and `clad_w` is not used.

# Arguments
- `clad_N`: cells in each cladding layer
- `fuel_N`: cells in the meat
- `clad_w`: width of each cladding layer [m]
- `meat_w`: width of the meat [m]

# Returns
The `2clad_N + fuel_N + 1` boundaries, ready for `Slab(; x=...)`.

# Examples
One cell in each 0.38 mm cladding layer and three across 0.51 mm of meat, in millimetres:
```jldoctest
julia> round.(1e3 .* Utilities.x_boundaries(1, 3, 0.38e-3, 0.51e-3); digits=3)
6-element Vector{Float64}:
 0.0
 0.38
 0.55
 0.72
 0.89
 1.27
```
[Model a clad plate or a fuel rod](@ref) builds the matching material matrix and power shape.
"""
function x_boundaries(clad_N, fuel_N, clad_w, meat_w)
    clad = fill(clad_w / max(clad_N, 1), clad_N)
    return [0; cumsum([clad; fill(meat_w / fuel_N, fuel_N); clad])]
end

"""
    cell_centers(channel) -> Vector
    cell_centers(sol, channel) -> Vector

The position of each cell's center along a channel [m], measured from its `inlet` port, for
plotting a profile: `lines!(ax, cell_centers(ch), sol[ch.T])`. Each center is the midpoint of
the two cell boundaries the channel recorded when it was built.

Cell `i` of every per-cell variable of the channel (`T`, `T_wall_left`, `q_left`, ...) sits
at the `i`-th position, in either flow direction. In reversed flow the coolant enters at the
`outlet` end and moves from the last position to the first. The channel's `g` says which end
is up:

| `g`         | the `inlet` is | the positions run       |
|:------------|:---------------|:------------------------|
| `-G_EARTH`  | at the top     | down from the top       |
| `+G_EARTH`  | at the bottom  | up from the bottom      |
| `0.0`       | level          | along the channel       |

# Arguments
- `channel`: a STREAM channel, such as `sys.cell.ch`
- `sol`: a steady or transient solution of the system holding `channel`, to read a length
  that is a design knob ([`@design_knob`](@ref STREAM.@design_knob))

# Returns
One position per cell, `n` in all.

# Throws
- `ArgumentError`: for a system that is not a STREAM channel, and from the one-argument
  form for a channel whose length is a design knob

# Examples
```jldoctest
julia> ch = Components.Channel(; name=:ch, n=4, geometry=Duct(1.0, Circular(0.01)));

julia> Utilities.cell_centers(ch)
4-element Vector{Float64}:
 0.125
 0.375
 0.625
 0.875
```
"""
function cell_centers(channel)
    z = Symbolics.value.(_cell_boundaries(channel))
    all(x -> x isa Real, z) || throw(ArgumentError(
        "the length of $(nameof(channel)) is a design knob: read it from a solution with " *
        "cell_centers(sol, channel)"))
    return _midpoints(z)
end

function cell_centers(sol, channel)
    z = map(_cell_boundaries(channel)) do boundary
        # A number is read as it is, also one a knob elsewhere in the duct wrapped as symbolic.
        value = Symbolics.value(boundary)
        return value isa Real ? value : sol.ps[boundary]
    end
    return _midpoints(z)
end

"""
    _midpoints(z) -> Vector

The midpoint of each pair of neighbouring boundaries in `z`, one fewer than `z` holds. The
boundaries may be any distance apart.
"""
_midpoints(z) = (z[1:(end - 1)] .+ z[2:end]) ./ 2

"""
    local_power_shift(power, relative_shift=1.0, percentile=90.0) -> Array

A power shape with its hottest rows raised by `relative_shift` and the rest lowered to keep
the total, for a local power uncertainty. This is Python STREAM's `local_power_shift`.

`power` is `nz × nx`, with `z` along the first axis, or a vector over `z`. The rows whose sum
is at or above the `percentile`-th percentile of the row sums are multiplied by
`relative_shift`, and every other row by the one factor that keeps the total. When every
nonzero row is at or above that percentile there is nothing to take the power from, and the
shape comes back unchanged; `percentile = 0` always does this.

# Arguments
- `power`: the power per cell
- `relative_shift`: the factor on the hottest rows (default 1.0, no shift)
- `percentile`: which rows count as the hottest, from 0 to 100; 100 is the hottest row alone
  (default 90)

# Returns
The shifted power, shaped like `power`.

# Examples
The peak raised by 10%, the other cells lowered to make up for it:
```jldoctest
julia> round.(Utilities.local_power_shift([1.0, 2.0, 3.0, 2.0], 1.1, 100); digits=6)
4-element Vector{Float64}:
 0.94
 1.88
 3.3
 1.88
```
"""
function local_power_shift(power::AbstractMatrix, relative_shift=1.0, percentile=90.0)
    rows = vec(sum(power; dims=2))
    hottest = rows .>= quantile(rows, percentile / 100)
    all(hottest[.!iszero.(rows)]) && return copy(power)
    total, raised = sum(power), sum(rows[hottest])
    shifted = power .* ((total - raised * relative_shift) / (total - raised))
    shifted[hottest, :] .= relative_shift .* power[hottest, :]
    return shifted
end

function local_power_shift(power::AbstractVector, relative_shift=1.0, percentile=90.0)
    return vec(local_power_shift(reshape(power, :, 1), relative_shift, percentile))
end
