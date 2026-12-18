"""
    built_by(sys) -> constructor or nothing

The constructor that built `sys`: a component, connector or arrangement, such as
`Components.ChannelAndContacts`, `Components.FlowPort` or `Assemblies.fuel_assembly`. Each is
marked `@component`, and ModelingToolkit records it on the system it returns. The record
stays with the system when it is composed and compiled.

# Arguments
- `sys`: a system, compiled or not, such as `ssys.asm.c1`

# Returns
The constructor: a function, or the model object `@mtkmodel` defines. `nothing` for a system
that records none, such as one [`assembly`](@ref) returns, or whose constructor is not a
global of its module.

# Example
```jldoctest
julia> pump = Components.Pump(1.0e5; name=:pump);

julia> Assemblies.built_by(pump) === Components.Pump
true
```
"""
function built_by(sys::ModelingToolkit.AbstractSystem)
    record = ModelingToolkit.get_gui_metadata(sys)
    isnothing(record) && return nothing
    (; mod, name) = record.type
    return isdefined(mod, name) ? getglobal(mod, name) : nothing
end
