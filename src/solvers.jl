"""
    solve_steady(ssys, op=Pair[]; t=0.0, solver=nothing, abstol=1e-8, reltol=1e-6,
                 kwargs...) -> SciMLSolution

Solve a compiled system to steady state, with every callable forcing evaluated at the time `t`.

The steady state is the root of `ssys` with each derivative set to zero and the time a
parameter, held at `t`: ModelingToolkit's `NonlinearSystem(ssys; bind_iv=false)`. A pump head
`f(t)` or a valve opening reads its value at `t`, so the steady state is the one a transient
starting at `t` starts from. It keeps the unknowns and observed quantities of `ssys`, with
observed ones evaluated at `t`.

With `solver=nothing`, NonlinearSolve chooses the root finder. A `DynamicSS` solver integrates
from `op` in a pseudo-time, with the model's time held at `t`, until the state stops changing.
That suits a loop whose root finder does not converge from the declared values, or a free
tank level that settles where its inflow and outflow balance. Its integration starts from
`BrownFullBasicInit`, so a guess off the algebraic equations is made consistent rather than
rejected.

An operating point is ModelingToolkit's single map over both unknowns and parameters, such as
`[ssys.pump.dP_pump => 6.0e4, ssys.ch.inlet.ṁ => 0.5]`. The full rules are in
[ModelingToolkit's initialization tutorial](https://docs.sciml.ai/ModelingToolkit/stable/tutorials/initialization/).

# Arguments
- `ssys`: compiled system from `mtkcompile`
- `op`: operating point, a `Vector{Pair}`. A parameter in it takes that value. An unknown in it
  is where the solve starts. An unknown left out starts from the value the model declares,
  and a derivative `mtkcompile` made an unknown, such as `L₊inlet₊ṁˍt`, from zero.
- `t`: the time the forcings are evaluated at (default 0.0)
- `solver`: `nothing` for NonlinearSolve's default, a NonlinearSolve algorithm, or
  `DynamicSS(alg)`
- `abstol`: absolute tolerance (default 1e-8)
- `reltol`: relative tolerance (default 1e-6)
- `kwargs...`: forwarded to `solve`, such as `maxiters` to bound a solve that may not converge

# Returns
A steady-state solution. Index it with the variables of `ssys`, `sol[ssys.component.variable]`,
and start a transient from it with `solve_transient(ssys, sol, times)`.

A solution with a channel's coolant or film temperature outside the coolant's
[`validity`](@ref STREAM.Substances.validity) is returned with the return code `Failure`, and
a warning lists where, as
[`Thresholds.temp_validity_report`](@ref STREAM.Thresholds.temp_validity_report) does.
"""
function solve_steady(
    ssys, op=Pair[]; t=0.0, solver=nothing, abstol=1e-8, reltol=1e-6, kwargs...,
)
    steady = ModelingToolkit.NonlinearSystem(ssys; bind_iv=false)
    # Without initialization: for a system whose unknowns are all observed, MTK's
    # initialization refers to variables it does not define.
    iv = ModelingToolkit.get_iv(ssys)
    op = Dict{Any,Any}([_dummy_derivatives(ssys) .=> 0.0; op; iv => t])
    residual = NonlinearProblem(steady, op; build_initializeprob=false)
    # The steady residual as an ODE in a pseudo-time, with the mass matrix of `ssys`: a root
    # finder solves it and `DynamicSS` integrates it, and either solution is indexed through
    # `steady`, where `t` is the parameter set above.
    f = ODEFunction{true}(
        (du, u, p, _) -> residual.f(du, u, p);
        mass_matrix=ModelingToolkit.calculate_massmatrix(ssys), sys=steady,
    )
    prob = SteadyStateProblem(f, residual.u0, residual.p)
    sol = solve(prob, solver; abstol, reltol, _dynamic_kwargs(solver, abstol)..., kwargs...)
    return _checked(sol, ssys)
end

"""
    _checked(sol, ssys) -> sol

`sol`, after the check [`solve_steady`](@ref) and [`solve_transient`](@ref) make of a solution
before returning it. One with a temperature outside the coolant's validity is returned with a
warning, and with the return code `Failure` in place of a successful one. A solve that failed
keeps its own code.
"""
function _checked(sol, ssys)
    rows = Thresholds.temp_validity_report(sol, ssys)
    isempty(rows) && return sol
    _warn_outside_validity(rows)
    SciMLBase.successful_retcode(sol) || return sol
    return SciMLBase.solution_new_retcode(sol, ReturnCode.Failure)
end

"""
    _warn_outside_validity(rows)

Warn of `rows`, the rows of a
[`Thresholds.temp_validity_report`](@ref STREAM.Thresholds.temp_validity_report), one per
line.
"""
function _warn_outside_validity(rows)
    lines = map(rows) do (; site, variable, cell, time, value, validity)
        from = isnothing(time) ? "" : " from $time s"
        T_min, T_max = validity
        "$site.$variable[$cell] = $(round(value; sigdigits=5)) °C$from, " *
        "outside $T_min to $T_max °C"
    end
    @warn "a coolant or film temperature is outside the range the coolant's properties " *
          "hold over, so this solution is not a success:\n" * join(lines, "\n")
end

"""
    _dummy_derivatives(ssys) -> Vector

The unknowns of `ssys` that are derivatives of other variables.

Index reduction can turn a derivative into an algebraic unknown, a dummy derivative, which
`mtkcompile` names by appending `ˍt` to the variable's name. Nothing declares a value for it,
and at a steady state it is zero.
"""
_dummy_derivatives(ssys) =
    filter(u -> endswith(string(ModelingToolkit.getname(u)), "ˍt"), unknowns(ssys))

"""
    _stateless(ssys) -> Bool

Whether `ssys` has no differential state: it has no unknowns, or every row of its mass
matrix is zero.
"""
function _stateless(ssys)
    isempty(unknowns(ssys)) && return true
    M = ModelingToolkit.calculate_massmatrix(ssys)
    return M isa AbstractMatrix && all(iszero, M)
end

"""
    _dynamic_kwargs(solver, abstol) -> NamedTuple

The keywords a steady solve passes to `solver`: for `DynamicSS`, the integration's, and none
for a root finder.

The integration starts from `BrownFullBasicInit`, so a guess off the algebraic equations is made
consistent rather than rejected. It keeps no dense output, which only feeds interpolation that
`DynamicSS` never reads, and with which OrdinaryDiffEq warns on a loop with no differential
states.
"""
function _dynamic_kwargs(::DynamicSS, abstol)
    return (; odesolve_kwargs=(; dense=false, initializealg=BrownFullBasicInit(; abstol)))
end
_dynamic_kwargs(_, _) = (;)

"""
    solve_transient(ssys, op, t; solver=Rodas5P(), callbacks=nothing, kwargs...) -> SciMLSolution

Solve a transient simulation over a time array, starting from the operating point `op`.

# Arguments
- `ssys`: compiled system from `mtkcompile`
- `op`: operating point, a `Vector{Pair}` (see [`solve_steady`](@ref)). A parameter in it
  takes that value for the whole run, including a callable one such as
  `ssys.pump.dP_pump_fn => f`. An unknown in it is its value at `t[1]`, used as given under
  the default `NoInit`. Anything left out takes the value the model declares.
- `t`: time array (e.g. `range(0, 100, length=1000)`); `tspan` derived as `(t[1], t[end])`
- `solver`: ODE solver (default `Rodas5P()`)
- `callbacks`: optional `CallbackSet` for user-supplied events (passed to DifferentialEquations
  `solve`); pre-wired for Flapper support
- `initializealg`: DAE initialization algorithm (default `SciMLBase.NoInit()`, which trusts the
  supplied `op` as a fully consistent initial condition). Pass `BrownFullBasicInit()`, from
  OrdinaryDiffEqNonlinearSolve, to have the solver solve the algebraic constraints for
  consistency at `t[1]` (holding the differential states fixed) before stepping. It is
  needed when `op` is an approximate or transplanted IC that does not exactly satisfy the
  algebraic equations, where `NoInit` + a stiff solver can abort at `t=0` (`dt` driven below
  floating-point epsilon, `NaN` error estimate).
- `build_initializeprob`: whether MTK builds an initialization problem. The default `nothing`
  lets MTK choose, except for a loop `mtkcompile` reduces to no differential states, such as a
  flapper and pump with no inertia, which gets `false`: it has nothing to make consistent, and
  the initialization problem MTK would build for it fails at `t[1]`.
- `kwargs...`: additional keyword arguments forwarded to `solve`

The solver steps onto every time in `t`, so each saved value is a step's own result rather
than an interpolation inside a step. A smooth run takes long steps, and values read off the
interpolant between them can stray well past the tolerance: a draining pool's level was off by
0.5 m that way. `tstops` passed by the caller are kept alongside.

# Returns
`SciMLBase.ODESolution`. Access time-dependent results via `sol[ssys.component.variable, :]`.
Its parameters are a copy taken at the end of the run. What follows a state machine, such as
`sol[ssys.pk.reactivity]`, keeps its values when the machine is reset or runs again.

A solution with a channel's coolant or film temperature outside the coolant's
[`validity`](@ref STREAM.Substances.validity) at a saved time is returned with the return code
`Failure` and a warning, as [`solve_steady`](@ref) returns one. A run that a callback ended on
purpose outside the range also comes back as `Failure`, not `Terminated`.
"""
function solve_transient(
    ssys, op, t; solver=Rodas5P(), callbacks=nothing,
    initializealg=SciMLBase.NoInit(), build_initializeprob=nothing, kwargs...,
)
    tspan = (Float64(t[1]), Float64(t[end]))
    isnothing(build_initializeprob) && _stateless(ssys) && (build_initializeprob = false)
    init = isnothing(build_initializeprob) ? (;) : (; build_initializeprob)
    op = [op; _unset_arrays(ssys)]
    prob = ODEProblem(ssys, op, tspan; warn_initialize_determined=false, init...)
    sol = _frozen(solve(prob, solver; saveat=t, callback=callbacks, initializealg,
                         merge(values(kwargs), _saved_steps(prob, t, kwargs))...))
    return _checked(sol, ssys)
end

"""
    _frozen(sol::ODESolution) -> ODESolution

`sol` with a copy of its parameters, a [`StateMachine`](@ref STREAM.Components.StateMachine)
a callable one follows included.

A solution computes an observed quantity, such as `sol[pk.reactivity]`, from its parameters
each time it is indexed. The copy holds the machine as the run left it, so the values stay
those of the run when the machine is reset or runs again.
"""
function _frozen(sol::SciMLBase.ODESolution)
    # The parameters are the one part of `sol` that a later run changes, through a machine they
    # hold. `discretes` holds the same object, so the two are copied together.
    p, discretes = deepcopy((sol.prob.p, sol.discretes))
    sol = SciMLBase.@set sol.prob.p = p
    return SciMLBase.@set sol.discretes = discretes
end

"""
    _unset_arrays(ssys) -> Vector{Pair}

`v => nothing` for each array variable whose initial condition in `ssys` holds `nothing` in
every element.

`mtkcompile` records such an entry for an array variable it removed, such as the wall of a
channel face no equation reads, and building an initialization system for the problem then
looks for an `Initial` parameter that does not exist. An explicit `nothing` in the operating
point drops the entry.
"""
function _unset_arrays(ssys)
    unset(v) = (u = SymbolicUtils.unwrap_const(v); u isa AbstractArray && all(isnothing, u))
    return [k => nothing for (k, v) in initial_conditions(ssys) if unset(v)]
end

"""
    _saved_steps(prob, t, kwargs) -> NamedTuple

The `solve` keywords that put a step end on every saved time: `tstops` holding `t` and any
`tstops` the caller passed.

A problem whose every unknown is algebraic has an all-zero mass matrix, and OrdinaryDiffEq
warns that its interpolation is not error controlled whenever `saveat` is given. With no saved
value interpolated that warning no longer applies, so for such a problem it is silenced unless
the caller passed their own `verbose`.
"""
function _saved_steps(prob, t, kwargs)
    user_stops = collect(Float64, get(kwargs, :tstops, Float64[]))
    tstops = sort!(unique!(vcat(collect(Float64, t), user_stops)))
    M = prob.f.mass_matrix
    stateless = M isa AbstractMatrix && all(iszero, M)
    (stateless && !haskey(kwargs, :verbose)) || return (; tstops)
    quiet = DEVerbosity(; rosenbrock_no_differential_states=SciMLLogging.Silent())
    return (; tstops, verbose=quiet)
end

"""
    solve_transient(ssys, t; kwargs...) -> SciMLSolution

Solve a transient from the values the model declares, with no operating point.

This suits a system whose defaults are the start wanted, such as a `PointKinetics` starting
critical, or one with no differential states, whose equations fix every value at every
instant. The keywords are those of the form that takes
an operating point.

# Arguments
- `ssys`: compiled system from `mtkcompile`
- `t`: the times to save at

# Returns
`SciMLBase.ODESolution`.
"""
solve_transient(ssys, t::AbstractVector; kwargs...) = solve_transient(ssys, Pair[], t; kwargs...)

"""
    _state_snapshot(ssys, sol) -> Vector{Pair}

Capture every state of a compiled system at a solved point as a symbolic initial-condition map,
one `unknown => value` per entry of `unknowns(ssys)`.

MTK's problem constructors take a symbolic map rather than a raw state vector. `unknowns(ssys)`
is the complete, non-redundant state, so this seeds a transient from a solved one without
depending on which variables `mtkcompile` kept.

Private, and used only by the [`solve_transient`](@ref) method below.
"""
_state_snapshot(ssys, sol) = [u => sol[u] for u in unknowns(ssys)]

"""
    solve_transient(ssys, sol_ss, t; overrides=Pair[], initializealg=BrownFullBasicInit(),
                    build_initializeprob=false, kwargs...)

Start a transient from an already-solved state.

Takes the full state of `ssys` from `sol_ss`, applies `overrides` (parameter or forcing changes,
such as shutting a pump with `ssys.pump.dP_pump => 0.0` or stepping a reactivity), and integrates
from there. This expresses the settle-then-perturb pipeline: solve a steady state, change one
thing, watch the transient.

Only the unknowns come from `sol_ss`. Every parameter takes the value the model declares
unless `overrides` sets it, so a parameter the steady solve's operating point changed has to
be changed again here. Otherwise the run starts from the steady state with that parameter back
at its declared value, and drifts away from it.

The default `BrownFullBasicInit` re-solves the algebraic constraints for the overridden parameters
while holding the differential states at their snapshotted values, so the start point stays
consistent even though the perturbation broke the old equilibrium. Transplanting the whole state by
symbol means the result does not depend on which variables MTK chose as states.

# Arguments
- `ssys`: compiled system from `mtkcompile`
- `sol_ss`: a solved state to start from (e.g. the result of `solve_steady`)
- `t`: time array; `tspan` derived as `(t[1], t[end])`
- `overrides`: `Vector{Pair}` of parameter/forcing changes applied at `t[1]`
- `initializealg`: DAE initialization, at the start and after every callback event (default
  `BrownFullBasicInit()`, with its `abstol` of 1e-10). A model whose algebraic residuals cannot
  get that small, such as a large heat balance in watts, needs a looser one, as
  `BrownFullBasicInit(; abstol=1e-8)`.
- `build_initializeprob`: build MTK's initialization problem (default `false`, so the run starts
  from the state of `sol_ss` and `initializealg` alone makes it consistent)
- `kwargs...`: forwarded to the lower-level `solve_transient`

# Returns
`SciMLBase.ODESolution`.
"""
function solve_transient(
    ssys, sol_ss::SciMLBase.AbstractSciMLSolution, t;
    overrides=Pair[], initializealg=BrownFullBasicInit(), build_initializeprob=false,
    kwargs...,
)
    # MTK's initialization, solved when the problem is built, can move a differential state off
    # the solution: on a plate loop it shifted one plate temperature by 0.46 K.
    op = Pair{Any,Any}[_state_snapshot(ssys, sol_ss); overrides]
    return solve_transient(ssys, op, t; initializealg, build_initializeprob, kwargs...)
end
