# Wire components together

A model is its components and the connections between them. There are two equal ways to put
them together:

- step by step: name the components with `@named`, join them with
  [`assembly`](@ref STREAM.Assemblies.assembly), and compile the result with `mtkcompile`;
- in one block: [`@assembly`](@ref) does all three.

The wiring functions below work the same in both. This page uses the block, and
[Step by step or in one block](@ref) compares the two.

```@example wiring
using STREAM
using STREAM.Components: Pump, Resistor, HeatExchanger
using STREAM.Assemblies: inseries, inparallel, weighted
using ModelingToolkit: connect
nothing # hide
```

## In series

[`inseries`](@ref STREAM.Assemblies.Connect.inseries) joins each component's outlet to the next
one's inlet. Naming the first component again at the end closes a loop:

```julia
inseries(pump, hx, pipe, pump)
```

## In parallel

[`inparallel`](@ref STREAM.Assemblies.Connect.inparallel) splits the flow leaving one component
into several branches and joins them into another. A branch is one component, or a tuple of
components in series:

```@example wiring
@assembly sys begin
    pump = Pump(1.0e4)
    hx = HeatExchanger(40.0)
    a = Resistor(1.0e3)
    b1 = Resistor(1.0e3)
    b2 = Resistor(1.0e3)
    inseries(pump, hx)
    inparallel(hx, [a, (b1, b2)], pump)  # branch b is b1 then b2
    pump.inlet.p ~ 1.0e5
end
sol = solve_steady(sys)
(a=sol[sys.a.inlet.ṁ], b=sol[sys.b1.inlet.ṁ])
```

Branch `b` has twice the resistance, so it takes half the flow of branch `a`.

## Any junction

`connect`, from ModelingToolkit, joins any number of ports into one junction: the pressure is
the same at all of them and the flows sum to zero. Use it for a network that is not a chain
of series and parallel blocks, as in the cube of [Hydraulic networks](../tutorials/02_hydraulic_networks.md):

```julia
connect(pump.outlet, r01.inlet, r02.inlet, r04.inlet)
```

## Many identical branches

A core of fifty identical assemblies is fifty copies of the same equations.
[`weighted`](@ref STREAM.Assemblies.Connect.weighted) makes one branch stand for `N`: the
junctions at its ends see `N` times its flow, and the solve carries one branch's unknowns.

```@example wiring
@assembly sys begin
    pump = Pump(1.0e4)
    hx = HeatExchanger(40.0)
    single = Resistor(1.0e3)
    extra = Resistor(1.0e3)
    many = weighted(50, single)  # single standing for 50 in parallel
    inseries(pump, hx)
    inparallel(hx, [many, extra], pump)
    pump.inlet.p ~ 1.0e5
end
sol = solve_steady(sys)
(total=sol[sys.pump.inlet.ṁ], each_of_many=sol[sys.single.inlet.ṁ], extra=sol[sys.extra.inlet.ṁ])
```

The fifty and the extra branch share the head, so each carries the same flow, and the pump
carries 51 times that. `weighted` returns a tuple of the systems along the branch, which goes
into the branch list as a path and which `@assembly` composes.

## Plates and channels

Thermal connections between a channel and a plate are one per axial cell.
[`faces`](@ref STREAM.Assemblies.Connect.faces) joins two faces cell by cell:

```julia
faces((ch, :thermal_right) => (fuel, :thermal_left))
```

[`face`](@ref STREAM.Assemblies.Connect.face) joins a vector of single-port components, such
as [`ConstantTemperature`](@ref STREAM.Components.ConstantTemperature) boundaries, to a face,
and [`port`](@ref STREAM.Assemblies.port) reaches one cell's port, or one variable of all of
them:

```julia
port(ch, :thermal_left, 3)        # the third cell's port, for connect
port(ch, :thermal_left, :T)       # the wall temperature of every cell
```

For the usual arrangements of plates and channels, use the ready-made ones in
[Build a fuel assembly](fuel_assembly.md).

## Step by step or in one block

These build the same model. Step by step, each component is named, connected, and listed
again for `assembly`:

```@example wiring
using ModelingToolkit: @named, mtkcompile

@named pump = Pump(1.0e4)
@named hx = HeatExchanger(40.0)
@named pipe = Resistor(1.0e3)
connections = [
    inseries(pump, hx, pipe, pump),
    pump.inlet.p ~ 1.0e5,
]
@named loop = assembly(connections, pump, hx, pipe)
sys = mtkcompile(loop)
nothing # hide
```

`@named` also takes a block, and returns the components it named, so they need no second
list. `@mtkcompile` names the model and compiles it:

```@example wiring
using ModelingToolkit: @mtkcompile

components = @named begin
    pump = Pump(1.0e4)
    hx = HeatExchanger(40.0)
    pipe = Resistor(1.0e3)
end
connections = [
    inseries(pump, hx, pipe, pump),
    pump.inlet.p ~ 1.0e5,
]
@mtkcompile sys = assembly(connections, components...)
nothing # hide
```

With `@assembly`, the connections go in the same block:

```@example wiring
@assembly sys begin
    pump = Pump(1.0e4)
    hx = HeatExchanger(40.0)
    pipe = Resistor(1.0e3)
    inseries(pump, hx, pipe, pump)
    pump.inlet.p ~ 1.0e5
end
nothing # hide
```

Go step by step to look at the model before it is compiled, or to compose it into a larger
one. Use the block to keep a model in one place: components built elsewhere join when a
connection uses them, and one that nothing connects gives a warning.

The model a block builds is every component built in it, and every component built before it
that a connection uses. A few cases need care:

- **A component used to build another.** After `plate = symmetric_plate(ch, fuel)`, the
  channel is part of the plate. Connect `plate.ch`, not `ch`. The error for `ch` gives the
  path to write.
- **A component reached through a variable.** The block finds `plate` where a line says
  `plate.ch`. If the lines use only `channel = plate.ch`, set before the block, put `plate`
  on a line of its own.
- **A component connected to nothing.** It stays in the model, so a point kinetics can be
  solved beside a loop. If it has ports, a forgotten connection is likelier, and there is a
  warning. A line with the component's name on its own says it is meant, and silences it.
- **A line that is not part of the model**, such as `push!(machine, transition)`, is an
  error. Put it before or after the block.

`r[1:3] = Resistor(1.0e3)` builds `r_1`, `r_2` and `r_3`, and `r` is the vector of them, in a
block as with `@named`. Lines can also sit in a `for` loop or an `if`. A component built in a
loop needs a name of its own: `r = Resistor(1.0e3; name=Symbol(:r, i))`.

Keywords after `end` go to `assembly` (`parameters`, `t`) or to `mtkcompile` (any other, such
as `fully_determined=false`).

## Fixing the pressure

A closed loop determines pressure differences only. Every model with a closed loop needs one
absolute pressure fixed, as an equation such as `pump.inlet.p ~ 1.0e5`. Without it, the
compiled system is singular. A loop open to a pool already has one: fix the pressure at the
pool.
