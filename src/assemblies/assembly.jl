"""
    assembly(connections, components...; name, parameters=[], t=t_nounits) -> System

Compose `components` into one system joined by `connections`.

`connections` may nest freely: a list can hold single equations next to the vectors
[`inseries`](@ref STREAM.Assemblies.Connect.inseries),
[`inparallel`](@ref STREAM.Assemblies.Connect.inparallel),
[`face`](@ref STREAM.Assemblies.Connect.face) and
[`faces`](@ref STREAM.Assemblies.Connect.faces) return, and broadcast equations such as
`ch.T_wall_left .~ T_wall`, with no splatting.

# Arguments
- `connections`: an `Equation`, or any vector or tuple of equations and nested collections
  of them
- `components`: the uncompiled systems to compose

# Keywords
- `name`: required, the system name. `@named sys = assembly(...)` supplies it.
- `parameters`: parameters the connections do not mention but the model needs, such as one
  a callback reads
- `t`: the independent variable

# Returns
Uncompiled `System`, ready for `mtkcompile`.

# Example
```julia
conns = [
    inseries(pump, hx, ch, pump),
    pump.inlet.p ~ 1.0e5,
    ch.T_wall_left .~ 100.0,
]
@named sys = assembly(conns, pump, hx, ch)
```
"""
function assembly(connections, components...; name, parameters=[],
                  t=ModelingToolkit.t_nounits)
    eqs = _flatten_eqs!(Equation[], connections)
    sys = isempty(parameters) ? System(eqs, t; name=name) :
          System(eqs, t, [], parameters; name=name)
    return compose(sys, components...)
end

"""
    built_by(sys) -> Union{Function,Nothing}

The function that built `sys`: the component, connector or arrangement, such as
`Components.ChannelAndContacts`, `Components.FlowPort` or `Assemblies.fuel_assembly`. Each is
marked `@component`, and ModelingToolkit records it on the system it returns. The record
stays with the system when it is composed and compiled.

# Arguments
- `sys`: a system, compiled or not, such as `ssys.asm.c1`

# Returns
The function, or `nothing` for a system no such function built, such as one
[`assembly`](@ref) returns.

# Example
```jldoctest
julia> pump = Components.Pump(1.0e5; name=:pump);

julia> Assemblies.built_by(pump) === Components.Pump
true
```
"""
function built_by(sys::ModelingToolkit.AbstractSystem)
    record = ModelingToolkit.get_gui_metadata(sys)
    return isnothing(record) ? nothing : getglobal(record.type.mod, record.type.name)
end

"""
    _flat(xs...) -> Vector{Equation}

Every equation in `xs`, in order, however they nest: single equations, vectors and tuples of
them, and the symbolic arrays a broadcast `.~` over a symbolic array gives.
"""
_flat(xs...) = _flatten_eqs!(Equation[], xs)

"""
    _flatten_eqs!(eqs, x) -> Vector{Equation}

Append every equation in `x` to `eqs`, descending into vectors, tuples and symbolic arrays.
"""
_flatten_eqs!(eqs, x::Equation) = push!(eqs, x)
# Iterating a symbolic array yields bare symbolic terms; scalarize materialises the equations.
_flatten_eqs!(eqs, x::ModelingToolkit.Symbolics.Arr) = _flatten_eqs!(eqs, scalarize(x))
function _flatten_eqs!(eqs, x::Union{AbstractArray,Tuple})
    foreach(e -> _flatten_eqs!(eqs, e), x)
    return eqs
end
_flatten_eqs!(eqs, x) = throw(ArgumentError("expected an equation or a collection of them, got $(typeof(x))"))
