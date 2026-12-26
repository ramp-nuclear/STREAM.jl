"""
    Limit

A limit on a quantity: a value, and the side of it that is safe. Made by [`at_least`](@ref)
and [`at_most`](@ref).
"""
struct Limit
    value::Float64
    safe::Symbol
end

"""
    at_least(value) -> Limit
    at_most(value) -> Limit

A limit a quantity is safe at or above (`at_least`), or at or below (`at_most`).

# Examples
```jldoctest
julia> Studies.at_least(1.3)
at least 1.3

julia> Studies.at_most(125)
at most 125
```
"""
at_least(value) = Limit(value, :above)

@doc (@doc at_least)
at_most(value) = Limit(value, :below)

"""
    issafe(limit, value) -> Bool

Whether `value` is on the safe side of `limit`, or on it.
"""
issafe(l::Limit, value) = l.safe === :above ? value >= l.value : value <= l.value

"""
    _worst(limit) -> Function

The reducer that picks the value nearest to breaking `limit`.
"""
_worst(l::Limit) = l.safe === :above ? minimum : maximum

Base.show(io::IO, l::Limit) =
    print(io, l.safe === :above ? "at least " : "at most ", _exactly(l.value))
