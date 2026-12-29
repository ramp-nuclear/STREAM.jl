# # A first loop
#
#md # *Download this tutorial as a [Julia script](01_first_loop.jl) or a
#md # [Jupyter notebook](01_first_loop.ipynb).*
#
# This tutorial builds the simplest useful model: a pump drives water around a closed loop
# through a heat exchanger and a heated pipe. Along the way it introduces the steps every
# STREAM.jl model goes through: create components, connect them, compile, solve, and read
# the results. It ends by checking the solution against the energy balance and against how
# turbulent friction scales with flow.
#
# ```mermaid
# flowchart LR
#     pump["Pump"] --> hx["HeatExchanger<br/>sets 40 °C"] --> ch["heated pipe"] --> pump
# ```
#
# ## Components
#
# Every component is a function that returns a model fragment, and takes its name as a
# keyword. The `@named` macro supplies the name from the variable it is assigned to.

using STREAM
using STREAM.Components: Pump, HeatExchanger, Channel
using STREAM.Assemblies: inseries
using ModelingToolkit: @named, mtkcompile, unknowns, equations

@named pump = Pump(3.0e4);

# A [`Pump`](@ref STREAM.Components.Pump) given a number raises the pressure by that many
# pascals, whatever the flow. Here it is 0.3 bar.

@named hx = HeatExchanger(40.0);

# A [`HeatExchanger`](@ref STREAM.Components.HeatExchanger) sets the temperature of the water
# leaving it, here to 40 °C, and takes away whatever heat that needs. It stands in for the
# secondary side of a real heat exchanger, so the loop reaches a steady state.

geometry = Duct(0.6, Circular(0.01))
@named ch = Channel(; n=10, geometry, h=5000.0);

# A [`Channel`](@ref STREAM.Components.Channel) is the heated pipe: 0.6 m long and 10 mm
# across, cut into 10 cells along its length. It has one face for each heated wall of its
# duct, and a circular pipe has one wall, `outer`. It is heated through a heat transfer
# coefficient of 5000 W/(m²·K) to a wall temperature we will set in a moment.
#
# ## Connections
#
# The components are joined by a list of equations. [`inseries`](@ref STREAM.Assemblies.Connect.inseries) connects outlets to
# inlets in the order given, and naming the pump again at the end closes the loop.

connections = [
    inseries(pump, hx, ch, pump),
    pump.inlet.p ~ 1.0e5,
    ch.T_wall_outer .~ 100.0,
];

# The second line fixes the pressure at one point. A closed loop determines only pressure
# differences, so one absolute value is needed, here 1 bar at the pump inlet. The third holds
# every cell's left wall at 100 °C. The `.~` broadcasts the equation over the cells.
#
# [`assembly`](@ref STREAM.Assemblies.assembly) joins the components and the connections into
# one model.

@named loop = assembly(connections, pump, hx, ch)
length(equations(loop))

# ## Compiling
#
# `mtkcompile` analyses the equations, eliminates everything that can be computed directly,
# and generates the code a solver runs.

sys = mtkcompile(loop)
foreach(println, unknowns(sys))

# Of all the variables in the model, the solver only has to find these: the coolant
# temperature in each cell and the mass flow. Everything else, the pressures, the friction,
# the outlet temperature, follows from them, and can still be read from a solution.
#
# ## In one block
#
# [`@assembly`](@ref) does the naming, the joining and the compiling in one block. It is a
# shorter way to write the same steps, and some of the later tutorials use it. A line that
# assigns a component names it after its variable, and every other line is a connection. An
# arrow path, `a --> b --> a`, gives the connections `inseries(a, b, a)` does:

@assembly sys begin
    pump = Pump(3.0e4)
    hx = HeatExchanger(40.0)
    ch = Channel(; n=10, geometry, h=5000.0)
    pump --> hx --> ch --> pump
    pump.inlet.p ~ 1.0e5
    ch.T_wall_outer .~ 100.0
end
length(unknowns(sys))

# A component built before the block, as all three were above, joins the model when a
# connection uses it.
#
# ## Solving
#
# [`solve_steady`](@ref) finds the state where nothing changes in time. A loop also has a
# trivial solution with no flow at all; every port's flow starts at 0.1 kg/s, which
# keeps the solver away from it.

sol = solve_steady(sys);

# Every variable of the model can be read by its name:

ṁ = sol[sys.ch.inlet.ṁ]

#-

T_out = sol[sys.ch.T_out]

# The water flows at about 0.6 kg/s and leaves the pipe a little over 2 °C warmer. The
# temperature rises along the pipe as it picks up heat, more slowly towards the outlet as the
# water gets closer to the wall temperature:

using CairoMakie
using STREAM.Utilities: cell_centers
z = cell_centers(sys.ch)
fig = Figure(size=(600, 350))
ax = Axis(fig[1, 1]; xlabel="distance along the pipe [m]", ylabel="water temperature [°C]")
scatterlines!(ax, z, sol[sys.ch.T])
fig

# ## Checking the energy balance
#
# At steady state the heat the wall gives the water is what the flow carries away. The
# channel reports the heat into each cell as `q_wall`:

Q_wall = sum(sol[sys.ch.q_wall])

# and the heat the flow carries is ``\dot m \int c_p\,dT`` from the inlet to the outlet.
# With ``c_p`` nearly constant over two kelvin, ``\dot m\,c_p\,\Delta T`` is close:

T_in = 40.0
Q_flow = ṁ * cₚ(H2O, (T_in + T_out) / 2) * (T_out - T_in)
@assert isapprox(Q_wall, Q_flow; rtol=1e-6);

# They agree, to the small difference between ``c_p`` at the mean temperature and its
# average over the range.
#
# ## Changing the pump head
#
# The pump head is a parameter of the compiled model, so a different value needs no rebuild.
# Pass it in the operating point:

sol2 = solve_steady(sys, [sys.pump.dP_pump => 4.0e4])
ṁ2 = sol2[sys.ch.inlet.ṁ]

# The pipe's friction follows Blasius, ``f \propto \text{Re}^{-1/4}``, so its pressure drop
# goes as ``f\,\dot m^2 \propto \dot m^{1.75}``. Raising the head from 0.3 to 0.4 bar should
# raise the flow by ``(4/3)^{1/1.75}``:

@assert isapprox(ṁ2 / ṁ, (4 / 3)^(1 / 1.75); rtol=5e-3)
(ṁ2 / ṁ, (4 / 3)^(1 / 1.75))

# The small difference is the water's viscosity, which changes with its temperature.
#
# ## What next
#
# [Hydraulic networks](02_hydraulic_networks.md) builds loops with parallel branches, where
# the flow divides, and with gravity, where the temperature of the water drives the flow.
