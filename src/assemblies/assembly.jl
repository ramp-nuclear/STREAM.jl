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
    @assembly name begin ... end [keyword=value ...]

Build the components and connections in the block, compose them with [`assembly`](@ref),
compile the result and assign it to `name`, a system named `name`.

Each line of the block is one of:

- an assignment, `pump = Pump(3.0e4)`. When the function called declares a `name` keyword,
  the line runs as `@named pump = Pump(3.0e4)`, and `r[1:3] = Resistor(1.0e3)` builds `r_1` to
  `r_3`. Any other assignment, such as `geom = Duct(...)`, runs as written. The variable is
  set in the scope around the block, so `pump` can be used after it.
- `@named x = f(...)`, for a function that takes `name` only through its `kwargs...`.
- a connection: an equation, a broadcast equation, a call that returns equations, such as
  `inseries(...)` or `pump.inlet.p ~ 1.0e5`, or a flow path drawn with arrows,
  `pump --> hx --> a || b --> pump`, read as
  [`@flowgraph`](@ref STREAM.Assemblies.Connect.@flowgraph) reads it.
- a system, or a vector or tuple of systems, on its own, to put it in the model.
- a `for`, `if` or `let` holding more such lines, or a `condition && line`. A `while` or a
  `try` is an error.

The model is every component built in the block, every component from outside it that a
connection uses, and every system on a line of its own. A system used to build another, such
as a channel handed to [`symmetric_plate`](@ref STREAM.Assemblies.symmetric_plate), is part of
that one, and connections reach it there, as `rods.cac`. A component built in the block may
stay unconnected, such as a point kinetics solved beside a loop; one with ports gives a
warning, which listing it on its own silences.

# Keywords
- `parameters`, `t`: passed to [`assembly`](@ref)
- any other, such as `fully_determined=false`: passed to `mtkcompile`

# Returns
The compiled `System`, also assigned to `name`.

# Example
```julia
@assembly loop begin
    pump = Pump(3.0e4)
    hx = HeatExchanger(40.0)
    ch = Channel(; n=10, geometry=Duct(0.6, Circular(0.01)), h=5000.0)
    pump --> hx --> ch --> pump
    pump.inlet.p ~ 1.0e5
    ch.T_wall_outer .~ 100.0
end
solve_steady(loop)[loop.ch.inlet.ṁ]
```
"""
macro assembly(name::Symbol, block::Expr, kwargs...)
    Meta.isexpr(block, :block) ||
        throw(ArgumentError("@assembly takes a name and a begin ... end block"))
    all(ex -> Meta.isexpr(ex, :(=)), kwargs) ||
        throw(ArgumentError("@assembly takes keywords after the block as `key=value`"))
    parts = gensym(:parts)
    in_scope = [:($(Expr(:isdefined, s)) ? $s : nothing) for s in _variables(block)]
    keywords = [Expr(:kw, ex.args...) for ex in kwargs]
    return esc(quote
        $parts = $_BlockParts()
        $(_collecting(block, parts))
        $name = $_compile_block($(QuoteNode(name)), $parts, Any[$(in_scope...)];
                                $(keywords...))
    end)
end

"""
    _BlockParts()

What the lines of an [`@assembly`](@ref) block gave as they ran: the `connections`, the
systems `built` by an assignment, and those `listed` on a line of their own.
"""
struct _BlockParts
    connections::Vector{Any}
    built::Vector{Any}
    listed::Vector{Any}
end
_BlockParts() = _BlockParts([], [], [])

"""
    _collecting(ex, parts) -> Expr

`ex` rewritten so that each line also adds its value to the [`_BlockParts`](@ref) in the
variable `parts`: an assignment through [`_add_built!`](@ref), any other line through
[`_add_line!`](@ref). The lines inside a `for` or a condition are rewritten in place, and a
`while` or a `try` is an `ArgumentError`.
"""
_collecting(ex, _) = ex
_collecting(ex::Symbol, parts) = :($_add_line!($parts, $ex, $(string(ex))))
function _collecting(ex::Expr, parts)
    (; head, args) = ex
    head in (:continue, :break) && return ex
    head in (:while, :try) &&
        throw(ArgumentError("@assembly does not collect the lines of a `$head`; use a " *
                            "`for` or an `if`, or put it before the @assembly block"))
    head === :block && return Expr(head, _collecting.(args, parts)...)
    # The first argument is the iteration, the condition or the bindings, not a line.
    head in (:for, :if, :elseif, :let, :&&, :||) &&
        return Expr(head, first(args), _collecting.(args[2:end], parts)...)
    head === :(=) && return :($_add_built!($parts, $(_auto_named(ex))))
    value = head in (:-->, :->) ? Assemblies.Connect._flow_expr(ex) : ex
    return :($_add_line!($parts, $value, $(string(ex))))
end

"""
    _auto_named(ex) -> Expr

The assignment `x = f(args...)` or `x[1:3] = f(args...)` rewritten to go through MTK's
`@named` when `f` takes a `name` keyword, by [`_takes_name`](@ref), and to run as written
otherwise. Any other assignment is returned as is.
"""
function _auto_named(ex)
    lhs, rhs = ex.args
    # `r[1:3] = ...` makes an array of components, and `rs[i] = ...` sets an element of one.
    isarray = Meta.isexpr(lhs, :ref, 2) && Meta.isexpr(last(lhs.args), :call) &&
              first(last(lhs.args).args) === :(:)
    ((lhs isa Symbol || isarray) && Meta.isexpr(rhs, :call)) || return ex
    f, args... = rhs.args
    keywords = mapreduce(_keywords, vcat, args; init=[])
    positional = filter(a -> !Meta.isexpr(a, (:parameters, :kw)), args)
    # Bound first, so that the arguments run once and `_takes_name` can see their types.
    values = gensym(:args)
    call = Expr(:call, f, Expr(:parameters, keywords...), :($values...))
    return quote
        $values = ($(positional...),)
        if $_takes_name($f, $values)
            $ModelingToolkit.@named $lhs = $call
        else
            $lhs = $call
        end
    end
end

"""
    _takes_name(f, args) -> Bool

Whether `f(args...)` accepts a `name` keyword and a method of `f` declares one. A function
that only collects `kwargs...` does not count, since what it forwards them to may not take a
`name`.
"""
_takes_name(f, args) = hasmethod(f, typeof(args), (:name,)) &&
    # Every method, since the one a default argument makes shows its keywords as `kwargs...`.
    any(m -> :name in Base.kwarg_decl(m), methods(f))

"""
    _keywords(arg) -> Vector

The keywords in `arg`, one argument of a call expression: those after its `;`, or a single
`key=value` before it.
"""
_keywords(arg) =
    Meta.isexpr(arg, :parameters) ? arg.args : Meta.isexpr(arg, :kw) ? [arg] : []

"""
    _add_built!(parts, x)

Add the systems in `x`, the value of an assignment, to `parts.built`. Other values, such as a
geometry, are not part of the model.
"""
_add_built!(parts, x) = _holds_systems(x) && append!(parts.built, _systems(x))

"""
    _add_line!(parts, x, line)

Add `x`, the value of the source `line`, to `parts`: systems to `parts.listed` and equations
to `parts.connections`. `nothing` is skipped, and any other value is an `ArgumentError`.
"""
function _add_line!(parts, x, line)
    if _holds_systems(x)
        append!(parts.listed, _systems(x))
    elseif _holds_equations(x)
        push!(parts.connections, x)
    elseif !isnothing(x)
        throw(ArgumentError("the line `$line` gives a $(typeof(x)), not equations or " *
                            "systems; put it before the @assembly block"))
    end
end

"""
    _compile_block(name, parts, in_scope; parameters=[], t, kwargs...) -> System

The compiled system of an [`@assembly`](@ref) block, from its [`_BlockParts`](@ref) and
`in_scope`, the values of the variables its lines read. `kwargs` go to `mtkcompile`.
"""
function _compile_block(name, parts, in_scope; parameters=[], t=ModelingToolkit.t_nounits,
                        kwargs...)
    connections = _flat(parts.connections)
    components = _block_components(parts, in_scope, _connected_names(connections))
    return mtkcompile(assembly(connections, components...; name, parameters, t); kwargs...)
end

"""
    _block_components(parts, in_scope, connected) -> Vector

The systems to compose: those built or listed in the block, and those among `in_scope` whose
name is in `connected`, the names the connections use. An `ArgumentError` names a connected
system that is none of these. A system built with ports and left unconnected gives a warning.
"""
function _block_components(parts, in_scope, connected)
    own = [parts.built; parts.listed]
    outside = mapreduce(_systems, vcat, filter(_holds_systems, in_scope); init=Any[])
    known = [own; outside]
    used = filter(s -> nameof(s) in connected && !(nameof(s) in nameof.(own)), outside)
    components = _outermost([own; used], known)
    for name in setdiff(connected, nameof.(components))
        place = _whereabouts(name, known)
        throw(ArgumentError("the connections use `$name`, which is $place"))
    end
    for s in components
        listed = any(l -> l === s, parts.listed)
        listed || nameof(s) in connected || !_has_ports(s) ||
            @warn "`$(nameof(s))` has ports, and no connection uses it"
    end
    return components
end

"""
    _whereabouts(name, known) -> String

The end of the error for a connection to the system `name` outside the model: the path to
connect instead, when it is part of another system in `known`, or how to put it in the model.
"""
function _whereabouts(name, known)
    for s in filter(s -> nameof(s) === name, known), top in _outermost(known, known)
        path = _path_to(s, top)
        isnothing(path) || return "part of `$(nameof(top))`; write `$path`"
    end
    return "not in the model; put it on a line of its own"
end

"""
    _path_to(target, system) -> Union{String,Nothing}

How to reach `target` from `system`, such as `"rods.cac"`, or `nothing` if it is not a part.
"""
function _path_to(target, system)
    for part in ModelingToolkit.get_systems(system)
        path = part === target ? string(nameof(part)) : _path_to(target, part)
        isnothing(path) || return "$(nameof(system)).$path"
    end
end

"""
    _outermost(systems, known) -> Vector

The distinct `systems` that are not part of another system in `known`: neither a view such as
`rods.cac`, whose name starts with its parent's, nor a system composed into another.
"""
function _outermost(systems, known)
    parts = Set{UInt}()
    collect_parts!(s) = for part in ModelingToolkit.get_systems(s)
        push!(parts, objectid(part))
        collect_parts!(part)
    end
    foreach(collect_parts!, known)
    isview(s) = length(ModelingToolkit.namespace_hierarchy(nameof(s))) > 1
    return filter(s -> !isview(s) && !(objectid(s) in parts), unique(objectid, systems))
end

_has_ports(s) = any(ModelingToolkit.isconnector, ModelingToolkit.get_systems(s))

"""
    _connected_names(connections) -> Set{Symbol}

The names of the top-level systems the equations use: `rods` for `rods.cac.inlet.p`.
"""
function _connected_names(connections)
    names = mapreduce(_used_names, vcat, connections; init=Symbol[])
    paths = ModelingToolkit.namespace_hierarchy.(names)
    # A name with no parent is a variable or parameter of the model itself.
    return Set(first(p) for p in paths if length(p) > 1)
end

"""
    _used_names(eq) -> Vector{Symbol}

The namespaced name of every connector `eq` joins, or of every variable it holds.
"""
function _used_names(eq)
    rhs = ModelingToolkit.Symbolics.value(eq.rhs)
    rhs isa ModelingToolkit.Connection && return collect(Symbol, nameof.(rhs.systems))
    # Look through operators, so that `D(tank.L)` gives `tank.L`.
    is_atomic = ModelingToolkit.OperatorIsAtomic{Nothing}()
    variables = ModelingToolkit.Symbolics.search_variables(eq; is_atomic)
    return Symbol[ModelingToolkit.getname(v) for v in variables]
end

"""
    _variables(ex) -> Vector{Symbol}

Every name in `ex` that could be a variable, including the names of keywords and properties.
"""
_variables(ex::Symbol) =
    Base.isidentifier(ex) && any(!=('_'), string(ex)) ? [ex] : Symbol[]
_variables(ex::Expr) = unique(mapreduce(_variables, vcat, ex.args; init=Symbol[]))
_variables(_) = Symbol[]

"""
    _systems(x) -> Vector

The systems in `x`, a system or an array or tuple of them, nested to any depth, such as a
vector of the paths [`weighted`](@ref STREAM.Assemblies.Connect.weighted) returns.
"""
_systems(x::ModelingToolkit.AbstractSystem) = Any[x]
_systems(xs) = mapreduce(_systems, vcat, xs; init=Any[])

"""
    _holds_systems(x) -> Bool

Whether `x` is a system or a non-empty array or tuple of systems.
"""
_holds_systems(x) = x isa ModelingToolkit.AbstractSystem ||
    (x isa Union{AbstractArray,Tuple} && !isempty(x) && all(_holds_systems, x))

"""
    _holds_equations(x) -> Bool

Whether `x` is an equation, a symbolic array of them, or a collection holding only those.
"""
_holds_equations(x) = x isa Union{Equation,ModelingToolkit.Symbolics.Arr} ||
    (x isa Union{AbstractArray,Tuple} && all(_holds_equations, x))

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
