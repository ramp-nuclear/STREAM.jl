"""
    FrictionResistor(; name, geometry, darcy=Blasius(), liquid=coolant()) -> System

Frictional pressure drop element, `ΔP = f · ṁ|ṁ| / (2ρA²) · (L/Dh)`.

The friction factor comes from `darcy`, a [`AbstractDarcyFactor`](@ref). Passing
[`Friction.RegimeDependent`](@ref) makes this the regime-switching friction resistor, with the
laminar/turbulent blend and, if asked for, the heated-wall viscosity correction.

# Arguments
- `name`: system name (Symbol)
- `geometry`: the [`Duct`](@ref)
- `darcy`: wall friction model ([`AbstractDarcyFactor`](@ref)), default [`Blasius`](@ref)
- `liquid`: coolant (`AbstractLiquid`), default
  [`coolant()`](@ref STREAM.Substances.coolant)

# Ports
- `inlet`, `outlet` -- `FlowPort` (pressure, mass flow, temperature)
"""
@component function FrictionResistor(;
    name,
    geometry::Duct,
    darcy::AbstractDarcyFactor=Blasius(),
    liquid::AbstractLiquid=coolant(),
)
    two = HydraulicTwoPort(; name)
    @unpack inlet, Δp, ṁ = two
    @variables Re(t) f(t)
    T_in = instream(inlet.T)
    eqs = [
        Re ~ STREAM.Re(liquid, T_in, ṁ, geometry),
        f ~ darcy(T_in, ṁ, liquid, geometry),
        Δp ~ -darcy_weisbach_dp(ṁ, ρ(liquid, T_in), f, geometry),
    ]
    return flow_relation(two, eqs)
end

"""
    Gravity(H, g=G_EARTH; name, liquid=coolant()) -> System

Hydrostatic pressure change for a vertical elevation change, `ΔP = ρ g H`.

# Arguments
- `H`: elevation change [m], positive = upward
- `g`: gravitational acceleration [m/s^2] (default [`G_EARTH`](@ref))
- `name`: system name (Symbol)
- `liquid`: coolant (`AbstractLiquid`), default
  [`coolant()`](@ref STREAM.Substances.coolant)

# Ports
- `inlet`, `outlet` -- `FlowPort` (pressure, mass flow, temperature)
"""
@component function Gravity(H, g=G_EARTH; name, liquid::AbstractLiquid=coolant())
    two = HydraulicTwoPort(; name)
    @unpack inlet, Δp = two
    @parameters H = H
    return flow_relation(two, [Δp ~ -ρ(liquid, instream(inlet.T)) * g * H])
end

"""
    Resistor(R; name) -> System

Generic flow resistance with a fixed resistance coefficient.

# Arguments
- `R`: resistance coefficient [Pa/(kg/s)]
- `name`: system name (Symbol)

# Ports
- `inlet`, `outlet` -- `FlowPort` (pressure, mass flow, temperature)
"""
@component function Resistor(R; name)
    two = HydraulicTwoPort(; name)
    @unpack Δp, ṁ = two
    @parameters R = R
    return flow_relation(two, [Δp ~ -R * ṁ])
end

"""
    ResistorFromKnownPoint(; name, dp=nothing, ṁ=nothing, behavior=:parabolic, T=nothing,
                           liquid=coolant()) -> System

A resistor built to pass through one known operating point `(dp, ṁ)`.

`dp` is `outlet.p - inlet.p` at the flow `ṁ`, so a resistor's is negative. There are three
behaviours:

- `:parabolic`, the default: `ΔP = K·ṁ·|ṁ|/(2ρ)` with `K = 2|dp|·ρ(T)/ṁ²`. It reproduces
  `dp` exactly at temperature `T` and scales with `1/ρ` away from it, which is how a form
  loss or an orifice behaves. Needs `T`.
- `:linear`: a [`Resistor`](@ref) with `R = -dp/ṁ`.
- `:constant`: a [`Pump`](@ref) holding `dp` whatever the flow, or holding `ṁ` when `dp` is
  not given.

This is how a loop gets calibrated against a measured operating point. Read `dp` and `ṁ` off
the plant for a component nobody has a correlation for, and the resistor reproduces them.

# Arguments
- `name`: system name (Symbol)
- `dp`: pressure difference `outlet.p - inlet.p` at the known point [Pa]
- `ṁ`: mass flow at the known point [kg/s]
- `behavior`: `:parabolic`, `:linear` or `:constant`
- `T`: coolant temperature at the known point [°C], for `:parabolic`
- `liquid`: coolant (`AbstractLiquid`), default
  [`coolant()`](@ref STREAM.Substances.coolant)

# Returns
Uncompiled `System` with `inlet` and `outlet` ports.

# Throws
- `ArgumentError`: when a value the behaviour needs is missing, when a parabolic `dp` is
  positive, or for an unknown behaviour
"""
@component function ResistorFromKnownPoint(;
    name, dp=nothing, ṁ=nothing, behavior::Symbol=:parabolic, T=nothing,
    liquid::AbstractLiquid=coolant(),
)
    dp === nothing && ṁ === nothing && throw(ArgumentError("give at least one of dp and ṁ"))
    if behavior === :constant
        return dp === nothing ? Pump(; name=name, ṁ0=ṁ) : Pump(dp; name=name)
    end
    if dp === nothing || ṁ === nothing
        throw(ArgumentError("a $behavior resistor needs both dp and ṁ"))
    end
    behavior === :linear && return Resistor(-dp / ṁ; name=name)
    if behavior !== :parabolic
        throw(ArgumentError("behavior :$behavior is not :constant, :linear or :parabolic"))
    end
    if dp > 0
        throw(ArgumentError("a parabolic resistor only drops pressure, so dp ≤ 0, got $dp"))
    end
    if T === nothing
        throw(ArgumentError("a parabolic resistor needs T, the known point's temperature"))
    end

    K = 2 * abs(dp) * ρ(liquid, T) / ṁ^2
    two = HydraulicTwoPort(; name)
    @unpack inlet, Δp, ṁ = two
    @parameters K = K
    return flow_relation(two, [Δp ~ -K * ṁ * abs(ṁ) / (2 * ρ(liquid, instream(inlet.T)))])
end

"""
    VolumetricFlowResistor(; name, k, klow=0.0,
                           density=(T -> ρ(coolant(), T))) -> System

Resistor quadratic in volumetric flow: `ΔP = k·Q·|Q| + klow·Q`, where `Q = ṁ/ρ` is the
volumetric flow rate. The `Q·|Q|` form keeps the drop direction-correct under flow reversal.

A **time-dependent** resistance (the "transistor" pattern: a branch whose resistance
collapses or grows over time) is expressed by passing `k` as a callable `(t) -> k`. It becomes
the callable parameter `k_fn`, which an operating point or `overrides` can replace with
another function of the same type, as `vfr.k_fn => g`.

# Arguments
- `name`: system name (Symbol)
- `k`: quadratic resistance coefficient [kg/m^7]; `Real` (fixed) or `Function` (time-varying
  via `k_fn` callable parameter)
- `klow`: linear (low-flow) coefficient [kg/(m^4·s)], default `0.0`
- `density`: the density [kg/m^3] used to turn mass flow into volumetric flow; `Real` for a
  constant, or `Function` `(T) -> rho` evaluated at the inlet stream temperature. Defaults to
  the current coolant at the inlet temperature.

# Ports
- `inlet`, `outlet` -- `FlowPort` (pressure, mass flow, temperature)
"""
@component function VolumetricFlowResistor(;
    name,
    k::Union{Real,Function},
    klow::Real=0.0,
    density::Union{Real,Function}=(T -> ρ(coolant(), T)),
)
    two = HydraulicTwoPort(; name)
    @unpack inlet, Δp, ṁ = two
    @parameters klow = klow
    k_now = if k isa Real
        only(@parameters k = k)
    else  # a function or other callable: a time-varying resistance as a callable parameter
        FType = typeof(k)
        only(@parameters (k_fn::FType)(..) = k)(t)
    end
    rho = density isa Real ? density : density(instream(inlet.T))
    q = ṁ / rho
    return flow_relation(two, [Δp ~ -(k_now * q * abs(q) + klow * q)])
end

"""
    LocalPressureDrop(; name, A1, A2, liquid=coolant()) -> System

Minor (local) pressure loss across a sudden area change `A1 -> A2`, after Idelchik tables
4.2 (expansion) and 4.10 (contraction). The loss is `ΔP = K·ṁ·|ṁ| / (2·ρ·A_min²)`,
where the coefficient `K` depends on the area ratio and Reynolds number and on the flow
direction: forward flow sees an expansion when `A2 ≥ A1` and a contraction otherwise, with
the roles swapped under reversal. The `ṁ·|ṁ|` form keeps the drop direction-correct.

# Arguments
- `name`: system name (Symbol)
- `A1`: upstream flow area [m^2]
- `A2`: downstream flow area [m^2]
- `liquid`: coolant (`AbstractLiquid`), default [`coolant()`](@ref
  STREAM.Substances.coolant), supplying the density and
  viscosity at the inlet stream temperature

# Ports
- `inlet`, `outlet` -- `FlowPort` (pressure, mass flow, temperature)
"""
@component function LocalPressureDrop(; name, A1, A2, liquid::AbstractLiquid=coolant())
    two = HydraulicTwoPort(; name)
    @unpack inlet, Δp, ṁ = two
    T_in = instream(inlet.T)
    K = LocalLoss.factor(ṁ, A1, A2, μ(liquid, T_in))
    drop = flow_relation(two, [Δp ~ -dp(ṁ, ρ(liquid, T_in), K, min(A1, A2))])
    return ModelingToolkit.setmetadata(drop, _FlowAreasKey, (; A1, A2))
end

"""
    _FlowAreasKey

The metadata key a [`LocalPressureDrop`](@ref) stores its two flow areas under, read back by
[`flow_areas`](@ref).
"""
struct _FlowAreasKey end

"""
    flow_areas(drop) -> NamedTuple

The upstream and downstream flow areas a [`LocalPressureDrop`](@ref) was built with.

# Arguments
- `drop`: a `LocalPressureDrop` system, such as `ssys.entry`

# Returns
`(; A1, A2)` [m²], as they were given.

# Throws
- `ArgumentError`: for a system that is not a `LocalPressureDrop`

# Example
```jldoctest
julia> entry = Components.LocalPressureDrop(; name=:entry, A1=2.0e-4, A2=1.0e-4);

julia> Components.flow_areas(entry)
(A1 = 0.0002, A2 = 0.0001)
```
"""
function flow_areas(sys::ModelingToolkit.AbstractSystem)
    a = ModelingToolkit.getmetadata(sys, _FlowAreasKey, nothing)
    isnothing(a) && throw(ArgumentError(
        "$(nameof(sys)) carries no flow areas: only a LocalPressureDrop does",
    ))
    return a
end
