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
`nothing`. A time past the end of a run that stopped early holds the last time the run reached
in `stopped_at`, and every other hole holds `nothing` there.
"""
struct Hole
    reason::String
    error::Any
    stopped_at::Union{Float64,Nothing}
end
Hole(reason, error) = Hole(reason, error, nothing)

"""
    Sweep

The solved cases of one model over every combination of its parameters' values.

[`sweep`](@ref) makes one, and so does `merge` of several. The cases are steady states, or the
states of a transient at each combination, and the last parameter is then `:time`. It keeps each
case's solution, so a question can ask for anything a solution can be indexed by. Printing it
lists the parameters, the outputs, the limits and the cases with no result.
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
    places::Vector{Vector{Int}}  # of the levels, among those solved before `at` chose
end
Sweep(ssys, parameters, levels, solutions, outputs, banded, limits, labels) =
    Sweep(ssys, parameters, levels, solutions, outputs, banded, limits, labels, nothing,
          collect.(eachindex.(levels)))

"""
    _as_study(sol) -> Sweep

A steady solution as a [`Sweep`](@ref) of one case, with nothing swept and no outputs,
limits or labels.
"""
_as_study(sol) = Sweep(nothing, Any[], Vector{Float64}[], fill(sol), fill(nothing), false,
                       Pair[], Pair[])

"""
    _as_study(sol::ODESolution, outputs=nothing, getters=Dict{Any,Any}()) -> Sweep

A transient solution as a [`Sweep`](@ref) over one parameter, `:time`, with no limits. Its cases
are the states it saved, each an [`Instant`](@ref STREAM.Components.Instant) that reads through
`getters`, with the part of `outputs` at its time.

An event saves the states before and after it at one time. The last is the case at that time,
and one before it is at the `prevfloat`, so that the times increase. The first case is the state
after any event at the start. The end of the time span is a [`Hole`](@ref) when the run was not
saved up to it.
"""
function _as_study(sol::ODESolution, outputs=nothing, getters=Dict{Any,Any}())
    isnothing(SciMLBase.get_saved_subsystem(sol)) || throw(ArgumentError(
        "the run was solved with save_idxs, and a study reads the whole state at each time: " *
        "solve it without"))
    saved = searchsortedlast(sol.t, first(sol.t)):lastindex(sol.t)
    times = [prevfloat(sol.t[k], searchsortedlast(sol.t, sol.t[k]) - k) for k in saved]
    cases = [Instant(sol.prob.f.sys, sol.u[k], _parameters_at(sol, time), time, getters)
             for (k, time) in zip(saved, times)]
    unsaved = filter(>(last(times)), [last(sol.prob.tspan)])
    cut = Hole("nothing was saved past $(_number(last(times))) s, and the run returned " *
               "$(sol.retcode)", nothing, last(times))
    solutions = [cases; fill(cut, length(unsaved))]
    return Sweep(nothing, Any[:time], [[times; unsaved]], solutions,
                 [_at_saved.(Ref(outputs), saved); map(Returns(nothing), unsaved)], false,
                 Pair[], Pair[TIME_LABEL])
end

"""
How time is named where no label is given for it.
"""
const TIME_LABEL = :time => Label("Time", "s")

"""
    _at_saved(outputs, k) -> outputs

The outputs of a transient at its `k`th saved time: a number as it is, and an array at `k` on
its last axis.
"""
_at_saved(x, _) = x
_at_saved(x::AbstractArray, k) = x[ntuple(Returns(:), ndims(x) - 1)..., k]
_at_saved(x::NamedTuple, k) = map(v -> _at_saved(v, k), x)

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
    sweep(ssys, op, parameter => values...; times, overrides=Pair[], callbacks=nothing,
          machines=(), transient=(;), kwargs...) -> Sweep

Solve the steady state of `ssys` at every combination of the given values, or with `times`, a
transient that starts from that steady state.

The system is compiled once and only its values change. A case that fails does not stop the
others: one whose solve throws or does not converge, or that `check` turns down, becomes a
hole, which [`holes`](@ref) lists with its reason.

With `times`, the study has one more parameter, `:time`, after those swept. Each combination is
solved to steady state at `first(times)`, and a transient runs from it with every parameter held
there, except those `overrides` changes. A case is one run at one of the `times`, after any event
at that time; what a run saves between the `times` is in no case. A run that stops early has no
result past its last state, and an answer `over` time takes it over the time it reached. A
run that `check` turns down, that saved nothing past its start, or that fails anywhere while
it carries `uncertainties`, has none at any time.

```julia
study = sweep(ssys, Pair[], ssys.fuel.power => 1e4:1e4:8e4, ssys.pump.ṁ0 => [0.2, 0.3];
              output=sol -> threshold_analysis(sol, ssys.ch; osv=q_OSV_saha_zuber),
              limits=[ssys.ch.T_wall_left => at_most(125.0)])

# The pump loses its head, and the reactor trips on low flow.
trips = sweep(ssys, Pair[], ssys.fuel.power => 1e4:1e4:8e4; times=0.0:0.1:10.0,
              overrides=[ssys.pump.dP_pump => 0.0],
              callbacks=machine_callbacks(ssys, machine), machines=[machine])
```

# Arguments
- `ssys`: compiled system from `mtkcompile`
- `op`: operating point every case starts from, as for [`solve_steady`](@ref
  STREAM.solve_steady): `name => value` pairs, or the empty `Pair[]` when the cases need no
  starting values
- `parameter => values`: what to sweep. A parameter of `ssys`, such as a component's or a
  design knob, and the numbers it takes. With none, the sweep is the one case `op` gives
- `output`: a function of the solution returning a `NamedTuple` of derived quantities, each a
  number or an array. The questions name them by their keys. With `times` it is given the whole
  transient, once. An array then has a value for each of `sol.t` along its last axis, as
  `sol[ssys.ch.T]` and [`threshold_analysis`](@ref STREAM.Thresholds.threshold_analysis) give
  them, and a number, such as the time of a trip, is the run's value at every time
- `check`: a function of the solution returning `nothing`, or a `String` saying why the case
  is no result, such as coolant past saturation in a single-phase model. With `times` it is
  given the whole transient, and turns down every time of it
- `uncertainties`: `input => Uncertainty(...)` pairs, as for [`uq`](@ref STREAM.UQ.uq). With
  them every output carries a band, at the cost of one derivative per case, or per run. A
  transient takes them only without `callbacks`, since no derivative follows a trip
- `limits`: `quantity => at_least(value)` or `quantity => at_most(value)` pairs, one for a
  quantity
- `labels`: `name => Label(text, unit, scale)` pairs, for parameters and quantities. Time is
  `Label("Time", "s")` unless `:time` is given another
- `solver`, `kwargs...`: forwarded to `solve_steady`. `maxiters` bounds a case that does not
  converge. With `times` they are still those of the steady solves, and only `abstol`, `reltol`
  and `maxiters` are taken beside `solver`
- `times`: the times to save each transient at, two or more
- `overrides`: `parameter => value` pairs that change at `first(times)`, as for
  [`solve_transient`](@ref STREAM.solve_transient). An override of a swept parameter leaves the
  swept value to the steady state alone
- `callbacks`: the callbacks of every run, such as `machine_callbacks(ssys, machine)`. A callback
  that keeps something of its own from one run to the next has to clear it in its `initialize`.
  One that sets a parameter changes it at the earlier times too, unless it is a discrete variable
  of the model
- `machines`: every `StateMachine` the model or the callbacks read, or the only one, reset before
  each case. With `callbacks`, leaving out one the model follows is an error. One that only a
  callback or a function of your own holds cannot be found, and stays tripped in the cases after
  the first that trips it
- `transient`: the keywords of `solve_transient` for the runs, such as
  `(; solver=FBDF(), reltol=1e-8)`. The band of a run takes its `solver`, `abstol`, `reltol` and
  `initializealg`, and no other

# Returns
A [`Sweep`](@ref), to ask with [`profile`](@ref), [`field`](@ref), [`collapse`](@ref) and
[`required`](@ref).

# Throws
- `ArgumentError`: for a parameter `ssys` does not have, one with no values or with the name
  of a column of the answers, a quantity with two limits, or a `t` other than 0 with
  `uncertainties`. Also for a keyword of a transient without `times` or outside `transient`, one
  that saves at other times, an override of what is not a parameter, a machine the model follows
  that `machines` leaves out, and `uncertainties` with `callbacks` or `machines`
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
    times=nothing,
    overrides=Pair[],
    callbacks=nothing,
    machines=(),
    transient=(;),
    solver=nothing,
    kwargs...,
)
    parameters = collect(Any, first.(axes))
    foreach(a -> _check_axis(ssys, a...), axes)
    allunique(_column.(isnothing(times) ? parameters : [parameters; :time])) ||
        throw(ArgumentError("a parameter is swept twice"))
    overrides, limits, labels = _pairs.((overrides, limits, labels))
    allunique(_column.(first.(limits))) || throw(ArgumentError(
        "limits names a quantity twice, and a quantity takes one limit"))
    run = _run(times; overrides, callbacks, machines=_machines(machines), transient)
    _check_start(run, uncertainties; kwargs...)
    _check_keywords(run, solver, kwargs)
    _check_parameters(ssys, first.(overrides))
    _check_machines(ssys, op, run)
    levels = Vector{Float64}[sort!(unique(Float64.(last(a)))) for a in axes]
    cases = map(Iterators.product(levels...)) do values
        _attempt(ssys, [op; parameters .=> values], run; output, check, uncertainties, solver,
                 kwargs...)
    end
    if !isnothing(run)
        cases = [_at_time(case, k) for case in cases, k in eachindex(run.times)]
        parameters, levels = [parameters; :time], [levels; [run.times]]
        labels = [labels; TIME_LABEL]
    end
    # `map` keeps the array of a sweep with nothing swept, which broadcasting would unwrap.
    solutions, outputs = map(first, cases), map(last, cases)
    all(s -> s isa Hole, solutions) && foreach(h -> _threw(h) && throw(h.error), solutions)
    return Sweep(ssys, parameters, levels, solutions, outputs, !isempty(uncertainties),
                 limits, labels)
end

_machines(machine::StateMachine) = [machine]
_machines(machines) = collect(StateMachine, machines)

"""
    _run(times; overrides, callbacks, machines, transient) -> NamedTuple or nothing

What each case of a sweep runs from its steady state, or `nothing` in a sweep of steady states.
`getters` holds one reader for each variable asked for, which every run shares: each is
compiled code.
"""
function _run(::Nothing; callbacks, given...)
    isnothing(callbacks) && all(isempty, values(given)) || throw(ArgumentError(
        "overrides, callbacks, machines and transient are for a sweep of transients: pass times"))
    return nothing
end
function _run(times; overrides, callbacks, machines, transient)
    times = sort!(unique(Float64.(times)))
    length(times) > 1 || throw(ArgumentError("times needs a start and an end"))
    return (; times, overrides, callbacks, machines, transient, getters=Dict{Any,Any}())
end

"""
    _check_keywords(run, solver, steady)

Throw an `ArgumentError` when a `run` is given a keyword that `sweep` sets itself, or when
`solver` or the other keywords of its `steady` solve are not for a steady solve.
"""
_check_keywords(::Nothing, _, _) = nothing
function _check_keywords((; transient), solver, steady)
    misplaced = collect(Symbol, keys(steady))
    given = [misplaced; keys(transient)...]
    any(startswith("save") ∘ string, given) && throw(ArgumentError(
        "every run is saved at times: take out saveat and the other save keywords"))
    isdisjoint(given, (:overrides, :callbacks, :callback)) || throw(ArgumentError(
        "overrides and callbacks go to sweep itself, by those names, and not in transient"))
    setdiff!(misplaced, (:abstol, :reltol, :maxiters))
    solver isa SciMLBase.AbstractODEAlgorithm && push!(misplaced, :solver)
    isempty(misplaced) || throw(ArgumentError(
        "the steady solves take a steady solver, abstol, reltol and maxiters, and not this " *
        "$(first(misplaced)): put it in transient=(; $(first(misplaced))=...)"))
end

"""
    _check_machines(ssys, op, run)

Throw an `ArgumentError` when a `run` with callbacks, which can move a `StateMachine`, leaves
out of its `machines` one that a callable parameter of `ssys` follows.
"""
_check_machines(_, _, ::Nothing) = nothing
function _check_machines(ssys, op, (; overrides, callbacks, machines))
    isnothing(callbacks) && return
    declared = _last_given([collect(initial_conditions(ssys)); op])
    for (p, value) in [declared; overrides]
        follower = SymbolicUtils.unwrap_const(value)
        hasproperty(follower, :machine) && follower.machine isa StateMachine || continue
        any(m -> m === follower.machine, machines) || throw(ArgumentError(
            "$(_fullname(p)) follows a StateMachine that machines leaves out: name it there, or " *
            "what trips it in one case leaves it tripped in the next"))
    end
end

"""
    _check_start(run, uncertainties; kwargs...)

Throw an `ArgumentError` when the steady solves cannot be at the time that `run` or `t` asks for,
or when no band can be taken along `run`.
"""
function _check_start(run, uncertainties; t=nothing, _...)
    isnothing(run) || isnothing(t) || throw(ArgumentError(
        "each steady state is solved at the first of times, so t does not go with times"))
    isempty(uncertainties) && return
    start = isnothing(run) ? something(t, 0.0) : first(run.times)
    iszero(start) || throw(ArgumentError(
        "uncertainties are taken at t = 0, so they do not go with t = $start"))
    isnothing(run) || isnothing(run.callbacks) && isempty(run.machines) || throw(ArgumentError(
        "uncertainties are carried by derivatives, which cannot follow a trip, so they do not " *
        "go with callbacks or machines: sample a TransientUQ with monte_carlo instead"))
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
    _attempt(ssys, op, run; kwargs...) -> (solution, outputs)

What [`_solve_case`](@ref) gives, or the [`Hole`](@ref) of the error it threw and `nothing`.
"""
function _attempt(args...; kwargs...)
    try
        return _solve_case(args...; kwargs...)
    catch err
        err isa InterruptException && rethrow()
        return Hole(first(split(sprint(showerror, err), '\n')), err), nothing
    end
end

"""
    _solve_case(ssys, op, run; output, check, uncertainties, solver, kwargs...)

One case of a sweep: `(solution, outputs)`, where `outputs` is what `output` returns, or a
[`Hole`](@ref) and `nothing`. With a `run` the two are vectors, over its times.
"""
function _solve_case(ssys, op, ::Nothing; output, check, uncertainties, solver, kwargs...)
    sol = solve_steady(ssys, op; solver, kwargs...)
    successful_retcode(sol) || return Hole("the solve returned $(sol.retcode)", nothing), nothing
    reason = check(sol)
    isnothing(reason) || return Hole(reason, nothing), nothing
    isnothing(output) && return sol, nothing
    isempty(uncertainties) && return sol, output(sol)
    # From the state just solved, so that the band is taken around the same root.
    problem = SteadyUQ(ssys, [op; unknowns(ssys) .=> sol[unknowns(ssys)]],
                       collect(Any, first.(uncertainties)); output, solver,
                       _among(kwargs, :abstol, :reltol)...)
    return sol, uq(local_sensitivities(problem), uncertainties...)
end

function _solve_case(ssys, op, run; output, check, uncertainties, solver, kwargs...)
    (; times, overrides, callbacks, machines, transient, getters) = run
    foreach(reset!, machines)
    steady = solve_steady(ssys, op; t=first(times), solver, kwargs...)
    successful_retcode(steady) ||
        return Hole("the steady solve returned $(steady.retcode)", nothing), nothing
    held = [p => steady.ps[p] for p in parameters(ssys)]
    sol = solve_transient(ssys, steady, times; overrides=_last_given([held; overrides]),
                          callbacks, transient...)
    successful_retcode(sol) || last(sol.t) > first(times) ||
        return Hole("the run saved nothing past its start and returned $(sol.retcode)",
                    nothing), nothing
    reason = check(sol)
    isnothing(reason) || return Hole(reason, nothing), nothing
    outputs = if isnothing(output)
        nothing
    elseif isempty(uncertainties)
        _along_time(output, sol)
    else
        problem = TransientUQ(ssys, [held; unknowns(ssys) .=> steady[unknowns(ssys)]],
                              collect(Any, first.(uncertainties)), times;
                              output=sol -> _along_time(output, sol), start=:steady,
                              steady_solver=solver, overrides=_last_given(overrides),
                              _among(transient, :solver, :abstol, :reltol, :initializealg)...)
        uq(local_sensitivities(problem), uncertainties...)
    end
    saved = _as_study(sol, outputs, getters)
    kept = map(times) do t
        k = findfirst(==(t), only(saved.levels))
        isnothing(k) || return k
        # Past the end of a run that stopped early, the last case is the hole.
        t > last(sol.t) || error("the run did not save its state at $t s")
        return lastindex(saved.solutions)
    end
    return saved.solutions[kept], saved.outputs[kept]
end

"""
    _at_time(case, k) -> (solution, outputs)

The `k`th time of a case of a sweep of transients. A hole is one at every time.
"""
_at_time((solution, _)::Tuple{Hole,Nothing}, _) = solution, nothing
_at_time((solutions, outputs), k) = solutions[k], outputs[k]

"""
    _last_given(pairs) -> Vector{Pair}

`pairs` with each key once, at the last value given for it.
"""
_last_given(pairs) =
    collect(Pair{Any,Any}, Dict{Any,Any}(Symbolics.unwrap(k) => v for (k, v) in pairs))

_among(kwargs, names...) = filter(k -> first(k) in names, pairs(kwargs))

"""
    _along_time(output, sol) -> NamedTuple

The outputs of a transient, an array over the saved times of arrays, as `sol[ssys.ch.T]` is,
made one array whose last axis is time.

# Throws
- `ArgumentError`: for an array whose last axis is not as long as `sol.t`
"""
function _along_time(output, sol)
    return map(output(sol)) do x
        x = x isa AbstractVector{<:AbstractArray} ? stack(x) : x
        x isa Number || size(x, ndims(x)) == length(sol.t) || throw(ArgumentError(
            "an output of a transient is a number, or an array with a value for each of sol.t " *
            "along its last axis: one has size $(size(x)), and the run saved " *
            "$(length(sol.t)) times"))
        return x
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
                 s.outputs[cases], s.banded, s.limits, s.labels, s.over, kept)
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
case is a hole when any of those it is made of is. Over time, a run that stopped early is made
of the times it reached.
"""
function _over(s::Sweep, (axis, reducer)::Pair)
    d, label = _dimension(s, axis), _label(s, axis)
    rest = setdiff(1:ndims(s.solutions), d)
    cases = map(along -> _taken(s, axis, along),
                eachslice(CartesianIndices(s.solutions); dims=Tuple(rest)))
    solutions = map(cases) do taken
        missed = findall(I -> _ishole(s, I), taken)
        isempty(missed) && return [s.solutions[I] for I in taken]
        first_missed = taken[first(missed)]
        return Hole(
            "there is none at $(length(missed)) of the $(length(taken)) values of " *
            "$(label.text), the first at " *
            "$(_in_unit(label, s.levels[d][first_missed[d]]; given=true)): " *
            s.solutions[first_missed].reason, nothing)
    end
    return Sweep(s.ssys, s.parameters[rest], s.levels[rest], solutions,
                 map(Returns(nothing), cases), s.banded, s.limits, s.labels,
                 Reduction(s, axis, reducer, cases), s.places[rest])
end

"""
    _past_stop(solution) -> Bool

Whether a case is a time past the end of a run that stopped early.
"""
_past_stop(h::Hole) = !isnothing(h.stopped_at)
_past_stop(_) = false

"""
    _taken(study, axis, along) -> Vector

The cases an answer over `axis` is made of, among those `along` it: all of them, or over time
all but the times past the end of a run that stopped early. Where no time is left, it is all
of them.
"""
function _taken(s::Sweep, axis, along)
    _same(axis, :time) || return collect(along)
    reached = filter(I -> !_past_stop(s.solutions[I]), along)
    return isempty(reached) ? collect(along) : reached
end

"""
    _stopped_early(study) -> Vector{Hole}

The first time past its end of each run that an answer over time took over the time it
reached.
"""
_stopped_early(s::Sweep) = _stopped_early(s.over)
_stopped_early(::Nothing) = Hole[]
function _stopped_early((; study, axis, cases)::Reduction)
    _same(axis, :time) || return _stopped_early(study.over)
    rest = Tuple(setdiff(1:ndims(study.solutions), _dimension(study, axis)))
    runs = eachslice(study.solutions; dims=rest)
    return Hole[first(filter(_past_stop, run))
                for (run, taken) in zip(runs, cases) if length(taken) < length(run)]
end

"""
    _show_stopped(io, study)

Print how many runs an answer over time took over the time they reached, and why the one that
stopped first has no result after it.
"""
function _show_stopped(io, s)
    stopped = _stopped_early(s)
    isempty(stopped) && return
    one = length(stopped) == 1
    print(io, "\n  $(length(stopped)) run", one ? "" : "s", " stopped early and ",
          one ? "is" : "are", " taken over the time reached", one ? ": " : ", the first: ",
          argmin(h -> h.stopped_at, stopped).reason)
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
that have one reason. Two cases with a solved value between them that `at` left out are not side
by side.
"""
function _hole_runs(s::Sweep)
    runs = Vector{CartesianIndex}[]
    place(I) = getindex.(s.places, Tuple(I))
    beside = [d == ndims(s.solutions) for d in 1:ndims(s.solutions)]
    joins(I, J) = place(J) - place(I) == beside &&
                  s.solutions[I].reason == s.solutions[J].reason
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
