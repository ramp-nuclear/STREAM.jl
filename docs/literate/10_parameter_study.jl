# # A parameter study
#
#md # *Download this tutorial as a [Julia script](10_parameter_study.jl) or a
#md # [Jupyter notebook](10_parameter_study.ipynb).*
#
# One solve says how a design behaves at one power and one flow. A design question is about
# many: how the margins shrink as the power rises, which flow a power needs, which limit is
# met first. Compiling a model takes far longer than solving it, so one compiled model can
# answer all of them. This tutorial sweeps the fuel plate of [A fuel plate between two
# channels](04_plate_and_channels.md) over its power and its flow, and asks the sweep those
# questions.
#
# ## The model
#
# The plate and its channel are those of the earlier tutorial:

using STREAM
using STREAM.Components: Pump, HeatExchanger, HeatDiffusion, Slab, ChannelAndContacts
using STREAM.Assemblies: inseries, symmetric_plate
using STREAM.Thresholds
using STREAM.Studies: sweep, profile, collapse, required, binding, table, at_least, at_most,
    Label
using STREAM.Utilities: cosine_shape, cell_centers
using ModelingToolkit: @named, mtkcompile

L, n, nx = 0.6, 20, 4
z_edges = range(0.0, L; length=n + 1)
plate = Slab(; x=range(0.0, 0.00127; length=nx + 1), z=z_edges, y=0.063,
             material=Solid(2700.0, 900.0, 180.0))
shape = repeat(cosine_shape(z_edges, 1.4) ./ nx, 1, nx)
@named fuel = HeatDiffusion(plate; power=2.5e4, power_shape=shape)
@named ch = ChannelAndContacts(; n, g=-G_EARTH,
                               geometry=Duct(L, Rectangular(0.067, 0.0024); heated=0.063))
@named cell = symmetric_plate(ch, fuel)
@named pump = Pump(; ṁ0=0.4)
@named hx = HeatExchanger(40.0)
@named loop = assembly([inseries(pump, hx, cell.ch, pump), pump.outlet.p ~ 1.7e5],
                       pump, hx, cell)
sys = mtkcompile(loop);

# ## What to compute in each case
#
# A sweep keeps every solution, so anything a solution can be indexed by, such as
# `sys.cell.ch.T`, can be asked for afterwards. What has to be computed from a solution goes
# into a function that returns it by name. Here those are two margins in every cell, the ratio
# to the onset of significant void and to the critical heat flux, and the wall temperature
# under a short name:

channel = sys.cell.ch
function margins(sol)
    m = threshold_analysis(sol, channel; osv=s -> q_OSV_saha_zuber(s) ./ s.q_flux,
                           chf=chfr(q_CHF_sudo_kaminaga))
    return (; m.osv, m.chf, T_wall=sol[channel.T_wall_left])
end;

# The model is single phase. Past saturation it still solves, and the numbers mean nothing.
# A check that returns a reason leaves such a case without a result:

boils(sol) = any(sol[channel.T] .>= sol[channel.T_sat]) ? "the coolant boils" : nothing;

# ## The sweep
#
# [`sweep`](@ref STREAM.Studies.sweep) solves every combination of the values it is given. Its
# second argument is the operating point every case starts from, `name => value` pairs as
# [`solve_steady`](@ref) takes them. It is empty here, written `Pair[]`, because the pump sets
# the flow and the cases need no starting values. What to sweep follows, as
# `parameter => values`. The limits the design has to respect are declared here, once; these
# values are for illustration. A [`Label`](@ref STREAM.Studies.Label) gives a name its text,
# its unit, and the factor that converts to that unit:

power, flow = sys.cell.fuel.power, sys.pump.ṁ0
study = sweep(sys, Pair[], power => (10:10:80) .* 1e3, flow => [0.1, 0.2, 0.3, 0.4];
              output=margins, check=boils,
              limits=[:osv => at_least(1.3), :chf => at_least(1.3),
                      :T_wall => at_most(125.0)],
              labels=[power => Label("Power per plate", "kW", 1e-3),
                      flow => Label("Mass flow", "kg/s"),
                      :osv => Label("OSV ratio"), :chf => Label("CHF ratio"),
                      :T_wall => Label("Wall temperature", "°C"),
                      channel.T => Label("Coolant temperature", "°C"),
                      :along => Label("Distance from the inlet", "m")])

# Printed, it lists what was swept and the cases with no result. At the lowest flows the
# highest powers boil the coolant.
#
# ## Along the channel
#
# [`profile`](@ref STREAM.Studies.profile) takes quantities with a value in each cell. `at` picks
# cases by the values that were swept, and `along` places the cells. With CairoMakie loaded,
# `plot` draws the answer:

using CairoMakie

z = cell_centers(channel)
fig_profile = plot(profile(study, channel.T, :T_wall; at=[power => 40e3, flow => 0.3], along=z))

# The wall is hottest past the middle of the plate, where the power has begun to fall but the
# coolant is still warming. A limit declared for a quantity is drawn wherever the quantity is.
# A parameter left out of `at` gives a line for each of its values:

fig_family = plot(profile(study, :T_wall; at=[flow => 0.3], along=z))

# ## The worst cell against a parameter
#
# [`collapse`](@ref STREAM.Studies.collapse) reduces each case to one number. It takes the
# smallest value for an `at_least` limit and the largest for an `at_most` one, the cell nearest
# to breaking the limit. `versus` is the parameter on the horizontal axis:

osv_by_power = collapse(study, :osv; versus=power)
fig_osv = plot(osv_by_power; crossing=(; label=true))

# The margin falls as the power rises, and the lines for the lowest flows stop where the
# coolant boils. A dot marks where each line meets the limit, and `label=true` writes the
# power there under it, read off a straight line between the cases on either side.
#
# Two parameters in `versus` make a map, with the limit as a contour and the cases with no
# result in grey:

fig_map = plot(collapse(study, :osv; versus=(power, flow)))

# ## The power each limit allows
#
# [`required`](@ref STREAM.Studies.required) turns the question around. It gives the value of one
# parameter at which each quantity meets its limit, here the power, at each value of another:

allowed = required(study, :osv, :chf, :T_wall; solve_for=power, versus=flow)

# Each sentence says which side of the value is safe. Drawn, the limits are three lines and
# the design has to stay below all of them:

fig_allowed = plot(allowed; shade=true)

# Only what was solved and found within every limit is left clear. The shading stops at the
# lowest and the highest flow swept, and the axis past them is blank, since nothing was swept
# there.
#
# [`binding`](@ref STREAM.Studies.binding) keeps the limit met first at each flow. Every answer is
# a table, with a row for each point, that DataFrames.jl reads as it is:

using DataFrames: DataFrame

first_met = DataFrame(table(binding(allowed)))
first_met[:, [:pump_ṁ0, :quantity, :value, :safe]]

# At low flow the critical heat flux limits the power, and at high flow the wall temperature
# does. A study of either one alone would allow too much power somewhere.
#
# ## Checking an answer
#
# `required` reads the value off straight lines between the solved cases. Solving the model
# at the power it gives shows how good that is. At 0.4 kg/s the hottest cell should sit at
# its 125 °C limit:

row = last(eachrow(first_met))
sol = solve_steady(sys, [power => row.value, flow => row.pump_ṁ0])
T_hot = maximum(sol[channel.T_wall_left])

#-

@assert row.quantity === :T_wall
@assert isapprox(T_hot, 125.0; atol=0.5)

# A finer sweep brings it closer.
#
# ## What next
#
# The [Studies reference](../reference/studies.md) starts from the figure or the number you want
# and says what to write for it. The how-to guides go further into one subject each:
#
# - [Ask your own question of a study](../howto/study_questions.md) sweeps a dimension, and asks
#   for the outlet, the hottest cell or a temperature that is not a limit, and solves again
#   the cases a poor start got wrong.
# - [Ask a transient the questions of a study](../howto/study_transients.md) solves a transient
#   in each case, such as a loss of flow at every power, and finds the power it allows.
# - [Change how a study's figure looks](../howto/study_figures.md) restyles a figure or leaves
#   parts of it out, and draws into axes of your own.
# - [Judge a study on its uncertainty](../howto/study_uncertainty.md) puts a band on every
#   margin and finds the power its conservative edge allows.
# - [Find out why a case has no result](../howto/study_holes.md) lists the cases that failed,
#   and says what the answers do about them.
# - [Show a temperature over the fuel](../howto/study_fields.md) draws a quantity on the
#   plate's own cells, for one case of a study or for one solution.
