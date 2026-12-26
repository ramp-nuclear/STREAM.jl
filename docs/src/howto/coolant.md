# Change the coolant

A component takes its coolant as the `liquid` keyword, light water ([`H2O`](@ref)) by
default. A model can instead name its coolant once with [`@coolant`](@ref) and leave the
keyword out. An explicit keyword wins over a `@coolant` block, a block over the session's
coolant, and that is `H2O` until `@coolant` sets it.

## Per component

Pass [`D2O`](@ref) to each component that carries coolant:

```@example coolant
using STREAM
using STREAM.Components: ChannelAndContacts, Gravity, ResistorFromKnownPoint
using ModelingToolkit: @named

geom = Duct(0.6, Rectangular(0.067, 0.0024); heated=0.063)
@named ch = ChannelAndContacts(; n=10, geometry=geom, liquid=D2O)
@named rise = Gravity(2.0; liquid=D2O)
@named orifice = ResistorFromKnownPoint(; dp=-2.0e3, ṁ=0.4, T=40.0, liquid=D2O)
nothing # hide
```

The heat transfer and friction models read their properties from the liquid the channel
passes them, so they need no change. The property functions take any liquid:

```@example coolant
(ρ(H2O, 50.0), ρ(D2O, 50.0), Tsat(H2O, 1.0e5), Tsat(D2O, 1.0e5))
```

## Once for a whole model

Build the components inside a `@coolant` block, and every `liquid` keyword left out takes the
block's coolant:

```@example coolant
using STREAM.Components: HeatExchanger, Pump
using STREAM.Assemblies: inseries

@coolant D2O begin
    @named pump = Pump(3.0e4)
    @named hx = HeatExchanger(40.0)
    @named core = ChannelAndContacts(; n=10, geometry=geom)
end
@named model = assembly([inseries(pump, hx, core, pump), pump.inlet.p ~ ATM], pump, hx, core)
@assert Substances.coolant(model.core) === D2O   # the channel keeps the block's coolant
Substances.coolant()
```

The components assigned inside the block stay defined after it, and `Substances.coolant()` is
back to `H2O` outside it. Every channel records the coolant it was built with, so a
`ChannelState` reads the right one after the block ends. `steady_state_guess` runs before any
model exists, so it reads the coolant in effect when it is called: call it inside the block, or
pass `liquid=`.

Without a block, `@coolant` sets the coolant for the rest of the session, until the next
`@coolant`:

```@example coolant
@coolant D2O
Substances.coolant()
```

```@example coolant
@coolant H2O
nothing # hide
```

A two-stream [`HeatExchanger`](@ref STREAM.Components.HeatExchanger) takes the coolant in
effect on its primary side only. Its secondary is another loop and stays `H2O` unless given
`secondary_liquid`.

## Properties frozen at one state

Calling a coolant at a temperature and pressure gives its properties there, as a
[`Substances.Liquid`](@ref):

```@example coolant
H2O(40.0, 1.7e5)
```

A `Liquid` is itself a coolant, whose properties do not change with temperature. Pass one as
`liquid` to remove the property variation from a model, as for a check against a hand
calculation. One can also be built from chosen values:

```@example coolant
simple = Substances.Liquid(; ρ=1000.0, cₚ=4180.0, μ=1.0e-3, κ=0.6)
ρ(simple, 90.0)
```

## A new coolant

A coolant is a type below [`Substances.AbstractLiquid`](@ref) with nine property methods, each
taking the liquid, a temperature in °C and a pressure in Pa. Here is a made-up liquid with
linear properties:

```@example coolant
import STREAM.Substances: density, vapor_density, specific_heat, viscosity, conductivity,
                          surface_tension, latent_heat, thermal_expansion, sat_temperature

struct LinearLiquid <: Substances.AbstractLiquid end
density(::LinearLiquid, T, p) = 1000.0 - 0.4 * T
vapor_density(::LinearLiquid, T, p) = 0.6
specific_heat(::LinearLiquid, T, p) = 4180.0
viscosity(::LinearLiquid, T, p) = 1.0e-3 * exp(-0.02 * (T - 20))
conductivity(::LinearLiquid, T, p) = 0.6
surface_tension(::LinearLiquid, T, p) = 0.06
latent_heat(::LinearLiquid, T, p) = 2.26e6
thermal_expansion(::LinearLiquid, T, p) = 0.4 / density(LinearLiquid(), T, p)
sat_temperature(::LinearLiquid, T, p) = 100.0 + 25.0 * log(p / 1.0e5)

(ρ(LinearLiquid(), 50.0), Tsat(LinearLiquid(), 2.0e5))
```

The two-argument forms, `ρ(liquid, T)` and `Tsat(liquid, p)`, come for free. Write the
methods as plain arithmetic, since a channel evaluates them on symbolic temperatures:
`exp` and `log` are fine, an `if` on `T` is not.

## Outside a coolant's range

The property fits of a coolant hold over a range of temperatures, its
[`Substances.validity`](@ref): 0.1 to 350 °C for `H2O` and 3.8 to 300 °C for `D2O`. Outside
it the two-argument forms, which are what the components call, keep the value at the edge:

```@example coolant
@assert μ(H2O, 600.0) == μ(H2O, 350.0)
Substances.validity(H2O)
```

Past their range the fits bend, some of them through zero, and a steady solve that wandered
there could settle on a state that balances only because of it. The three-argument form,
`μ(H2O, 600.0, ATM)`, is the fit as published, at any temperature.

A solution with a temperature outside the range was solved with held properties there, so it
does not describe the model at those temperatures. [`solve_steady`](@ref) and
[`solve_transient`](@ref) return it with the return code `Failure` and a warning that names
the temperature farthest outside, and
[`Thresholds.domain_report`](@ref) lists every such coolant and wall temperature in the
channels of a steady or transient solution, by channel and cell:

```julia
Thresholds.domain_report(sol, sys)   # empty when every channel temperature is inside
```

A new coolant declares its range with one more method, and a coolant without one is never
held:

```@example coolant
Substances.validity(::LinearLiquid) = (0.0, 200.0)
@assert ρ(LinearLiquid(), 300.0) == ρ(LinearLiquid(), 200.0)
```

## Pressure

Components call the two-argument forms, at atmospheric pressure. A coolant whose properties
depend on pressure can define its own two-argument method to choose a different one. That
method then replaces the hold at the edge of the range for that property.
