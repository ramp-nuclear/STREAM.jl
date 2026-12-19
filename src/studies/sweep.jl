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

"""
    Label(text, unit="", scale=1.0)

How a parameter or a quantity prints and is drawn: its text, its unit, and the factor that
takes a value to that unit, as in `Label("Power per plate", "kW", 1e-3)` for a power in watts.
"""
struct Label
    text::String
    unit::String
    scale::Float64
end
Label(text, unit="") = Label(text, unit, 1.0)

"""
    _number(x) -> String

`x` to four significant digits, with no trailing `.0`.
"""
_number(x) = _exactly(round(x; sigdigits=4))
_exactly(x) = replace(string(x), r"\.0$" => "")

"""
    _in_unit(label, value; given=false) -> String

A value in the unit of its label: to four digits, or for a value the user gave, such as a limit,
as it was `given`.
"""
_in_unit(l::Label, value; given=false) =
    strip("$(given ? _as_given(value * l.scale) : _number(value * l.scale)) $(l.unit)")

# Ten digits drop only what the scale's own rounding adds, as in 0.0024 * 1e3.
_as_given(x) = _exactly(round(x; sigdigits=10))

"""
    _fullname(key) -> String

The name of a parameter or a quantity with its components, such as `cell.ch.T`, or
`cell.ch.T[1]` for one element of it.
"""
_fullname(key::Symbol) = string(key)
_fullname(key::Function) = string(nameof(key))
function _fullname(key)
    whole = replace(string(key), "(t)" => "", "₊" => ".", r"\[\d+:.*$" => "")
    return replace(whole, r"^\((.*)\)" => s"\1")
end

"""
    _column(key) -> Symbol

The column of a table that holds the parameter or quantity `key`: its full name, so that two
components' parameters of the same name stay apart, with `_` for the dots.
"""
_column(key) = Symbol(replace(_fullname(key), "." => "_"))

_same(a, b) = isequal(Symbolics.unwrap(a), Symbolics.unwrap(b))

"""
    _lookup(pairs, key, default)

The value `pairs` gives `key`, which may be symbolic, or `default`.
"""
function _lookup(pairs, key, default)
    i = findfirst(p -> _same(first(p), key), pairs)
    return isnothing(i) ? default : last(pairs[i])
end

_pairs(p::Pair) = Pair[p]
_pairs(ps) = collect(Pair, ps)

"""
    Hole

A case of a [`Sweep`](@ref) that gave no result: the `reason`, and the `error` it threw, or
`nothing`.
"""
struct Hole
    reason::String
    error::Any
end

"""
    Sweep

The solved cases of one model over every combination of its parameters' values: steady states
from [`sweep`](@ref), or from `merge` of several, or the saved times of a transient. It keeps
each case's solution, so a question can ask for anything a solution can be indexed by. Printing
it lists the parameters, the outputs, the limits and the cases with no result.
"""
struct Sweep{S,N,C<:AbstractArray{<:Any,N},O<:AbstractArray{<:Any,N},R}
    ssys::S
    parameters::Vector{Any}
    levels::Vector{Vector{Float64}}
    solutions::C
    outputs::O
    banded::Bool
    limits::Vector{Pair}
    labels::Vector{Pair}
    over::R  # the Reduction that made it, in an answer asked with `over`, or nothing
end
Sweep(ssys, parameters, levels, solutions, outputs, banded, limits, labels) =
    Sweep(ssys, parameters, levels, solutions, outputs, banded, limits, labels, nothing)

"""
    _as_study(sol) -> Sweep

A steady solution as a [`Sweep`](@ref) of one case, with nothing swept and no outputs,
limits or labels.
"""
_as_study(sol) = Sweep(nothing, Any[], Vector{Float64}[], fill(sol), fill(nothing), false,
                       Pair[], Pair[])

"""
    _as_study(sol::ODESolution) -> Sweep

A transient solution as a [`Sweep`](@ref) over one parameter, `:time`, with no outputs or
limits. Its cases are the states it saved, each an [`Instant`](@ref STREAM.Components.Instant).

An event saves the states before and after it at one time. The last is the case at that time,
and one before it is at the `prevfloat`, so that the times increase. The first case is the state
after any event at the start. The end of the time span is a [`Hole`](@ref) when the run was not
saved up to it.
"""
function _as_study(sol::ODESolution)
    isnothing(SciMLBase.get_saved_subsystem(sol)) || throw(ArgumentError(
        "the run was solved with save_idxs, and a study reads the whole state at each time: " *
        "solve it without"))
    saved = searchsortedlast(sol.t, first(sol.t)):lastindex(sol.t)
    times = [prevfloat(sol.t[k], searchsortedlast(sol.t, sol.t[k]) - k) for k in saved]
    getters = Dict{Any,Any}()
    cases = [Instant(sol.prob.f.sys, sol.u[k], _parameters_at(sol, time), time, getters)
             for (k, time) in zip(saved, times)]
    unsaved = filter(>(last(times)), [last(sol.prob.tspan)])
    cut = Hole("nothing was saved past $(_number(last(times))) s, and the run returned " *
               "$(sol.retcode)", nothing)
    solutions = [cases; fill(cut, length(unsaved))]
    return Sweep(nothing, Any[:time], [[times; unsaved]], solutions,
                 fill(nothing, length(solutions)), false, Pair[],
                 Pair[:time => Label("Time", "s")])
end

"""
    _parameters_at(sol, time) -> parameters

The parameters of a transient at `time`: those of its problem, with the discrete variables that
events change, when it has any, at the values they had then.
"""
_parameters_at(sol, time) = is_parameter_timeseries(sol) isa Timeseries ?
    copy(parameter_values_at_time(sol, sol, time)) : sol.prob.p

"""
    sweep(ssys, op, parameter => values...; output=nothing, check=Returns(nothing),
          uncertainties=(), limits=Pair[], labels=Pair[], solver=nothing, kwargs...) -> Sweep

Solve the steady state of `ssys` at every combination of the given values.

The system is compiled once and only its values change. A case that fails does not stop the
others: one whose solve throws or does not converge, or that `check` turns down, becomes a
hole, which [`holes`](@ref) lists with its reason.

```julia
study = sweep(ssys, Pair[], ssys.fuel.power => 1e4:1e4:8e4, ssys.pump.ṁ0 => [0.2, 0.3];
              output=sol -> threshold_analysis(sol, ssys.ch; osv=q_OSV_saha_zuber),
              limits=[ssys.ch.T_wall_left => at_most(125.0)])
```

# Arguments
- `ssys`: compiled system from `mtkcompile`
- `op`: operating point every case starts from, as for [`solve_steady`](@ref
  STREAM.solve_steady): `name => value` pairs, or the empty `Pair[]` when the cases need no
  starting values
- `parameter => values`: what to sweep. A parameter of `ssys`, such as a component's or a
  design knob, and the numbers it takes. With none, the sweep is the one case `op` gives
- `output`: a function of the solution returning a `NamedTuple` of derived quantities, each a
  number or an array. The questions name them by their keys
- `check`: a function of the solution returning `nothing`, or a `String` saying why the case
  is no result, such as coolant past saturation in a single-phase model
- `uncertainties`: `input => Uncertainty(...)` pairs, as for [`uq`](@ref STREAM.UQ.uq). With
  them every output carries a band, at the cost of one derivative per case
- `limits`: `quantity => at_least(value)` or `quantity => at_most(value)` pairs
- `labels`: `name => Label(text, unit, scale)` pairs, for parameters and quantities
- `solver`, `kwargs...`: forwarded to `solve_steady`. `maxiters` bounds a case that does not
  converge

# Returns
A [`Sweep`](@ref), to ask with [`profile`](@ref), [`field`](@ref), [`collapse`](@ref) and
[`required`](@ref).

# Throws
- `ArgumentError`: for a parameter `ssys` does not have, one with no values or with the name
  of a column of the answers, or a `t` other than 0 with `uncertainties`
- a case's own error, when no case gave a result
"""
function sweep(
    ssys,
    op,
    axes::Pair...;
    output=nothing,
    check=Returns(nothing),
    uncertainties=(),
    limits=Pair[],
    labels=Pair[],
    solver=nothing,
    kwargs...,
)
    parameters = collect(Any, first.(axes))
    foreach(a -> _check_axis(ssys, a...), axes)
    allunique(_column.(parameters)) || throw(ArgumentError("a parameter is swept twice"))
    isempty(uncertainties) || iszero(get(kwargs, :t, 0.0)) || throw(ArgumentError(
        "uncertainties are taken at t = 0, so they do not go with t = $(kwargs[:t])"))
    levels = Vector{Float64}[sort!(unique(Float64.(last(a)))) for a in axes]
    cases = map(Iterators.product(levels...)) do values
        _solve_case(ssys, [op; parameters .=> values]; output, check, uncertainties, solver,
                    kwargs...)
    end
    # `map` keeps the array of a sweep with nothing swept, which broadcasting would unwrap.
    solutions, outputs = map(first, cases), map(last, cases)
    all(s -> s isa Hole, solutions) && foreach(h -> _threw(h) && throw(h.error), solutions)
    return Sweep(ssys, parameters, levels, solutions, outputs, !isempty(uncertainties),
                 _pairs(limits), _pairs(labels))
end

_threw(h::Hole) = !isnothing(h.error)

"""
    _check_axis(ssys, parameter, values)

Throw an `ArgumentError` when `parameter` cannot be swept over `values`.
"""
function _check_axis(ssys, parameter, values)
    name = _fullname(parameter)
    is_parameter(ssys, parameter) || throw(ArgumentError("$name is not a parameter"))
    isempty(values) && throw(ArgumentError("$name has no values to sweep"))
    _column(parameter) in _COLUMNS &&
        throw(ArgumentError("$name is the name of a column of the answers: rename it"))
end

"""
The columns the answers add to a case's parameters.
"""
const _COLUMNS = (
    :quantity, :value, :nominal, :lower, :upper, :inner_lower, :inner_upper, :bound,
    :cell, :along, :x, :z, :target, :safe, :crossings, :from, :to, :beyond, :across_hole,
    :gaps, :reason,
)

"""
    _solve_case(ssys, op; output, check, uncertainties, solver, kwargs...) -> (solution, outputs)

One case of a sweep: its solution and what `output` returns, or a [`Hole`](@ref) and `nothing`.
"""
function _solve_case(ssys, op; output, check, uncertainties, solver, kwargs...)
    try
        sol = solve_steady(ssys, op; solver, kwargs...)
        successful_retcode(sol) ||
            return Hole("the solve returned $(sol.retcode)", nothing), nothing
        reason = check(sol)
        isnothing(reason) || return Hole(reason, nothing), nothing
        isnothing(output) && return sol, nothing
        isempty(uncertainties) && return sol, output(sol)
        # From the state just solved, so that the band is taken around the same root.
        problem = SteadyUQ(ssys, [op; unknowns(ssys) .=> sol[unknowns(ssys)]],
                           collect(Any, first.(uncertainties)); output, solver,
                           filter(k -> first(k) in (:abstol, :reltol), kwargs)...)
        return sol, uq(local_sensitivities(problem), uncertainties...)
    catch err
        err isa InterruptException && rethrow()
        return Hole(first(split(sprint(showerror, err), '\n')), err), nothing
    end
end

_ishole(s::Sweep, I) = s.solutions[I] isa Hole

"""
    holes(study) -> Vector{<:NamedTuple}

The cases of a [`Sweep`](@ref) that gave no result: each one's parameter values and the
`reason`.
"""
holes(s::Sweep) =
    [(; _case(s, I)..., s.solutions[I].reason) for I in CartesianIndices(s.solutions)
     if _ishole(s, I)]

_case(s::Sweep, I) =
    NamedTuple(_column(p) => s.levels[d][I[d]] for (d, p) in enumerate(s.parameters))

"""
    merge(a::Sweep, b::Sweep, more::Sweep...) -> Sweep

One study of the cases of several sweeps of the same question, such as a sweep and a second
one that solves some of its cases again from a better operating point.

Along each parameter the merged study takes every value any sweep has, so its cases are every
combination of those values. Values of a parameter that are `isapprox` to each other, with an
`atol` of `√eps` times the largest of them, are one value, spelled as `a` gives it. A case no
sweep has is a hole. Where both sweeps have the case, the one with a result is kept; where both
or neither have a result, `b`'s. More than two sweeps merge in turn, from the left.

# Arguments
- `a`, `b`, `more`: sweeps of one compiled system, the same result of `mtkcompile`, over the
  same parameters, in the same order, with the same outputs, limits and labels, and all with
  or all without uncertainties. Their operating points, solvers and swept values may differ.
  `merge` sees the names of the outputs and whether they carry a band, not the `output`,
  `check` and `uncertainties` that made them, so make every sweep with the same ones

# Returns
A [`Sweep`](@ref), to ask as any other.

# Throws
- `ArgumentError`: naming the sweep that differs from the first, and what differs
"""
function Base.merge(a::Sweep, b::Sweep, more::Sweep...)
    foreach(((k, s),) -> _check_merged(a, s, k + 1), enumerate((b, more...)))
    return foldl(_merge, (b, more...); init=a)
end

"""
    _check_merged(a, s, k)

Throw an `ArgumentError` when `s`, the `k`th sweep given to `merge`, is not of the same
question as `a`, the first.
"""
function _check_merged(a::Sweep, s::Sweep, k)
    a.ssys === s.ssys || throw(ArgumentError(
        "sweep $k is of another system: merge needs sweeps of one compiled system, the same " *
        "result of mtkcompile"))
    differ = [what for (what, same) in (
        "parameters swept" => length(a.parameters) == length(s.parameters) &&
                              all(_same.(a.parameters, s.parameters)),
        "outputs" => _same_outputs(a, s),
        "limits" => _same_pairs(a.limits, s.limits),
        "labels" => _same_pairs(a.labels, s.labels),
        "uncertainties" => a.banded == s.banded,
    ) if !same]
    isempty(differ) || throw(ArgumentError(
        "sweep $k differs from the first in its $(join(differ, ", ", " and ")): merge needs " *
        "them the same"))
end

"""
    _merge(a, b) -> Sweep

The merged study of two sweeps that `merge` has checked.
"""
function _merge(a::Sweep, b::Sweep)
    atols = [sqrt(eps()) * maximum(abs, [la; lb]) for (la, lb) in zip(a.levels, b.levels)]
    levels = [sort!(_distinct([la; lb], atol))
              for (la, lb, atol) in zip(a.levels, b.levels, atols)]
    cases = map(CartesianIndices(Tuple(length.(levels)))) do I
        _kept(_entry(a, levels, I, atols), _entry(b, levels, I, atols))
    end
    return Sweep(a.ssys, a.parameters, levels, map(first, cases), map(last, cases),
                 a.banded, a.limits, a.labels)
end

"""
    _distinct(values, atol) -> Vector{Float64}

`values` in order, without those within `atol` of one kept before them.
"""
_distinct(values, atol) =
    foldl((kept, v) -> any(isapprox(v; atol), kept) ? kept : [kept; v], values;
          init=Float64[])

"""
    _same_outputs(a, b) -> Bool

Whether two sweeps' solved cases have outputs of the same names. A sweep with no case solved
agrees with any other.
"""
function _same_outputs(a::Sweep, b::Sweep)
    function named(s)
        I = findfirst(x -> !(x isa Hole), s.solutions)
        return isnothing(I) ? nothing : _names(s.outputs[I])
    end
    na, nb = named(a), named(b)
    return isnothing(na) || isnothing(nb) || na == nb
end
_names(::Nothing) = ()
_names(output) = keys(output)

"""
    _same_pairs(a, b) -> Bool

Whether two lists of `key => value` pairs give each key that either names the same value.
"""
_same_pairs(a, b) =
    all(k -> isequal(_lookup(a, k, nothing), _lookup(b, k, nothing)), first.([a; b]))

"""
    _entry(study, levels, I, atols) -> (solution, outputs) or nothing

The case of `study` at the values `levels` gives the index `I`, each within its `atols`, or
`nothing` when the study does not have those values.
"""
function _entry(s::Sweep, levels, I, atols)
    J = [findfirst(isapprox(l[k]; atol), sl)
         for (l, sl, k, atol) in zip(levels, s.levels, Tuple(I), atols)]
    any(isnothing, J) && return nothing
    K = CartesianIndex(J...)
    return (s.solutions[K], s.outputs[K])
end

"""
    _kept(a, b) -> (solution, outputs)

Of the cases two merged sweeps have at one place, the one a merged study keeps: the one with
a result, `b`'s when both or neither have one, and a hole where neither sweep has the place.
"""
_kept(::Nothing, ::Nothing) = (Hole("neither merged sweep has this case", nothing), nothing)
_kept(a, ::Nothing) = a
_kept(::Nothing, b) = b
_kept(a, b) = first(b) isa Hole && !(first(a) isa Hole) ? a : b

_label(s::Sweep, key) = _lookup(s.labels, key, Label(_fullname(key)))
_limit(s::Sweep, key) = _lookup(s.limits, key, nothing)

"""
    _describe(study, pairs) -> String

Parameters at their values in words, such as `Mass flow = 0.3 kg/s`.
"""
_describe(s::Sweep, pairs) = join(map(pairs) do (p, values)
    label = _label(s, p)
    "$(label.text) = $(join([_in_unit(label, v; given=true) for v in values], ", "))"
end, ", ")

"""
    _dimension(study, parameter) -> Int

Which dimension of the sweep `parameter` is.
"""
function _dimension(s::Sweep, parameter)
    d = findfirst(p -> _same(p, parameter), s.parameters)
    isnothing(d) || return d
    _is_reduced(s.over, parameter) && throw(ArgumentError(
        "the answer is taken over $(_label(s, parameter).text), so it cannot also be versus " *
        "or solve_for"))
    swept = isempty(s.parameters) ? "nothing is swept" :
            "the sweep has " * join(_fullname.(s.parameters), ", ")
    throw(ArgumentError("$(_fullname(parameter)) is not swept; $swept"))
end

"""
    _select(study, at) -> Sweep

`study` with only the values `at` names of each parameter in it.
"""
function _select(s::Sweep, at)
    _check_once("at", at)
    kept = Vector{Int}[eachindex(l) for l in s.levels]
    for (p, values) in at
        d = _dimension(s, p)
        isempty(values) && throw(ArgumentError("at names no value of $(_fullname(p))"))
        kept[d] = sort!(unique(_level(s, d, value) for value in values))
    end
    # `map` keeps the array of a sweep with nothing swept, which indexing would unwrap.
    cases = map(CartesianIndex, Iterators.product(kept...))
    return Sweep(s.ssys, s.parameters, getindex.(s.levels, kept), s.solutions[cases],
                 s.outputs[cases], s.banded, s.limits, s.labels)
end

"""
    _level(study, d, value) -> Int

Which of the values of dimension `d` is `value`. Of several that are equal to it but for
rounding, the last, as a transient holds the state after an event last.
"""
function _level(s::Sweep, d, value)
    levels = s.levels[d]
    return @something findfirst(==(value), levels) findlast(≈(value), levels) throw(
        ArgumentError("$(_fullname(s.parameters[d])) = $value was not solved; its values are " *
                      join(_as_given.(levels), ", ")))
end

"""
    _check_once(keyword, pairs)

Throw an `ArgumentError` when `pairs`, given as `keyword`, name one parameter twice.
"""
_check_once(keyword, pairs) = allunique(_column.(first.(pairs))) || throw(ArgumentError(
    "$keyword names a parameter twice: give it once, with all its values or one reducer"))

"""
    _cases(study) -> (solved, holes)

The indices of the cases with a result, and of those without.
"""
function _cases(s::Sweep)
    cases = CartesianIndices(s.solutions)
    return [I for I in cases if !_ishole(s, I)], [I for I in cases if _ishole(s, I)]
end

"""
    Reduction

How a study came from another, `study`, with the parameter `axis` reduced away: `reducer` takes
the values along it to one, or with `nothing`, the reducer of each quantity's limit does, and
`cases[I]` are the indices in `study` of those that case `I` is made of.
"""
struct Reduction{S<:Sweep,F,C}
    study::S
    axis::Any
    reducer::F
    cases::C
end

"""
    _is_reduced(reduction, parameter) -> Bool

Whether `parameter` is one that a [`Reduction`](@ref), or one before it, reduced away.
"""
_is_reduced(::Nothing, _) = false
_is_reduced((; study, axis)::Reduction, parameter) =
    _same(axis, parameter) || _is_reduced(study.over, parameter)

"""
    _over(study, axis => reducer) -> Sweep

`study` with one parameter less. A quantity in one of its cases is, cell by cell, the `reducer`
of its values along `axis`, or the worst of them for its limit when `reducer` is `nothing`. A
case is a hole when any of those it is made of is.
"""
function _over(s::Sweep, (axis, reducer)::Pair)
    d, label = _dimension(s, axis), _label(s, axis)
    rest = setdiff(1:ndims(s.solutions), d)
    cases = eachslice(CartesianIndices(s.solutions); dims=Tuple(rest))
    solutions = map(cases) do along
        missed = findall(I -> _ishole(s, I), along)
        isempty(missed) && return [s.solutions[I] for I in along]
        k = first(missed)
        return Hole("there is none at $(length(missed)) of the $(length(along)) values of " *
                    "$(label.text), the first at " *
                    "$(_in_unit(label, s.levels[d][k]; given=true)): " *
                    s.solutions[along[k]].reason, nothing)
    end
    return Sweep(s.ssys, s.parameters[rest], s.levels[rest], solutions,
                 map(Returns(nothing), cases), s.banded, s.limits, s.labels,
                 Reduction(s, axis, reducer, cases))
end

"""
    _asked(study, at, over) -> Sweep

The cases a question is asked of: those of `study` that `at` selects, taken over the parameters
in `over`, one after the other.
"""
function _asked(s::Sweep, at, over)
    over = _reductions(over)
    _check_once("over", over)
    return foldl(_over, over; init=_select(s, _pairs(at)))
end

"""
    _reductions(over) -> Vector{Pair}

The `parameter => reducer` pairs of `over`, with `nothing` for a parameter given alone.
"""
_reductions(over::Union{AbstractVector,Tuple}) = Pair[_reduction(o) for o in over]
_reductions(over) = Pair[_reduction(over)]
_reduction(p::Pair) = p
_reduction(axis) = axis => nothing

"""
    _over_text(study) -> String

What a study was reduced over, in words, such as `max over Time from 0 to 5 s`, or `""` for one
that was not.
"""
_over_text(s::Sweep) = isnothing(s.over) ? "" : _over_text(s.over)
function _over_text((; study, axis, reducer)::Reduction)
    name = _reducer_text(reducer)
    label, levels = _label(study, axis), study.levels[_dimension(study, axis)]
    text = (isempty(name) ? "reduced " : name) * "over $(label.text) from " *
           _range_text(label, first(levels), last(levels))
    return join(filter(!isempty, [_over_text(study), text]), ", ")
end

"""
    _reducer_text(reducer) -> String

The name of a reducer as it goes in front of a quantity, as `"max "`. An anonymous function has
none.
"""
function _reducer_text(f)
    f === identity && return ""
    isnothing(f) && return "worst "
    f === minimum && return "min "
    f === maximum && return "max "
    return startswith(string(nameof(f)), '#') ? "" : "$(nameof(f)) "
end

"""
    _read(study, I, quantity, sigma) -> NamedTuple

A quantity in the solved case `I`: its `nominal` value, the `lower` and `upper` edges of its
band, and `inner_lower` and `inner_upper`, the edges of the systematic part alone. The band is
the systematic part plus `sigma` standard deviations, and closes onto the nominal value for a
quantity with no uncertainty.
"""
_read(s::Sweep, I, q, sigma) = _read(s.over, s, I, q, sigma)
function _read(::Nothing, s, I, q::Symbol, sigma)
    isnothing(s.outputs[I]) && throw(ArgumentError(
        "there is no output $q: outputs come from the output keyword of sweep"))
    haskey(s.outputs[I], q) || throw(ArgumentError(
        "the sweep has no output $q; it has $(join(keys(s.outputs[I]), ", "))"))
    out = s.outputs[I][q]
    s.banded || return _exact(out)
    return _band(out.nominal, out.sys, sigma .* out.stat)
end
_read(::Nothing, s, I, q::Function, _) = _exact(q(s.solutions[I]))
_read(::Nothing, s, I, q, _) = _exact(s.solutions[I][q])
function _read((; study, axis, reducer, cases)::Reduction, _, I, q, sigma)
    bands = [_read(study, J, q, sigma) for J in cases[I]]
    reducer = @something reducer _limit_reducer(study, q, axis)
    return NamedTuple(edge => _each(reducer, getproperty.(bands, edge))
                      for edge in keys(first(bands)))
end

"""
    _limit_reducer(study, quantity, given) -> Function

The reducer that a limit gives its quantity. `given` is what was written without one.
"""
function _limit_reducer(s::Sweep, q, given)
    limit = _limit(s, q)
    isnothing(limit) && throw(ArgumentError(
        "$(_fullname(q)) has no limit to take a reducer from: write " *
        "$(_fullname(given)) => minimum"))
    return _worst(limit)
end

"""
    _each(reducer, values) -> value

The `reducer` of each element over a list of arrays of one shape, or of a list of numbers.
"""
_each(reducer, values::AbstractVector{<:Number}) = reducer(values)
_each(reducer, values) =
    map(reducer, eachslice(stack(values); dims=Tuple(1:ndims(first(values)))))

_exact(v) = _band(v, zero(v), zero(v))
_band(v, systematic, random) =
    (; nominal=v, lower=v .- systematic .- random, upper=v .+ systematic .+ random,
     inner_lower=v .- systematic, inner_upper=v .+ systematic)

"""
    _values_text(values) -> String

The values of a parameter, or the ends of them and how many there are past eight.
"""
function _values_text(values)
    length(values) > 8 || return join(_number.(values), ", ")
    return "$(_number(first(values))) to $(_number(last(values))), $(length(values)) values"
end

function Base.show(io::IO, ::MIME"text/plain", s::Sweep)
    n = length(s.solutions)
    print(io, "Sweep of $n case$(n == 1 ? "" : "s"), $(length(holes(s))) with no result")
    for (p, values) in zip(s.parameters, s.levels)
        print(io, "\n  ", _fullname(p), ": ", _values_text(values))
    end
    solved = findfirst(!isnothing, s.outputs)
    isnothing(solved) || print(io, "\n  outputs: ", join(keys(s.outputs[solved]), ", "),
                               s.banded ? ", with uncertainty" : "")
    isempty(s.limits) ||
        print(io, "\n  limits: ", join(("$(_fullname(q)) $l" for (q, l) in s.limits), ", "))
    _show_holes(io, s)
end

"""
    _show_holes(io, study)

Print the reason of the cases with no result, one line for those side by side along the last
parameter that share it, up to eight lines.
"""
function _show_holes(io, s)
    runs = _hole_runs(s)
    for cases in first(runs, 8)
        at = map(eachindex(s.parameters)) do d
            label, ends = _label(s, s.parameters[d]), (first(cases)[d], last(cases)[d])
            "$(label.text) = $(_range_text(label, s.levels[d][collect(ends)]...))"
        end
        place = isempty(at) ? "" : " at " * join(at, ", ")
        print(io, "\n  no result$place: ", s.solutions[first(cases)].reason)
    end
    length(runs) > 8 && print(io, "\n  and at $(sum(length, runs[9:end])) more")
end

"""
    _hole_runs(study) -> Vector

The indices of the cases with no result, in lists of those side by side along the last parameter
that have one reason.
"""
function _hole_runs(s::Sweep)
    runs = Vector{CartesianIndex}[]
    beside = CartesianIndex(ntuple(d -> Int(d == ndims(s.solutions)), ndims(s.solutions)))
    joins(I, J) = J - I == beside && s.solutions[I].reason == s.solutions[J].reason
    for I in sort(last(_cases(s)); by=Tuple)
        !isempty(runs) && joins(last(last(runs)), I) ? push!(last(runs), I) : push!(runs, [I])
    end
    return runs
end

"""
    _range_text(label, low, high) -> String

Two values in the unit of their label, such as `0 to 5 s`, or one when they are equal.
"""
function _range_text(l::Label, low, high)
    to = _in_unit(l, high; given=true)
    return low == high ? to : "$(_as_given(low * l.scale)) to $to"
end
