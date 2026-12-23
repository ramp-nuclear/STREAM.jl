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

channel = sys.cell.ch
function margins(sol)
    m = threshold_analysis(sol, channel; osv=s -> q_OSV_saha_zuber(s) ./ s.q_flux,
                           chf=chfr(q_CHF_sudo_kaminaga))
    return (; m.osv, m.chf, T_wall=sol[channel.T_wall_left])
end;

boils(sol) = any(sol[channel.T] .>= sol[channel.T_sat]) ? "the coolant boils" : nothing;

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

using CairoMakie

z = cell_centers(channel)
fig_profile = plot(profile(study, channel.T, :T_wall; at=[power => 40e3, flow => 0.3], along=z))

fig_family = plot(profile(study, :T_wall; at=[flow => 0.3], along=z))

osv_by_power = collapse(study, :osv; versus=power)
fig_osv = plot(osv_by_power; crossing=(; label=true))

fig_map = plot(collapse(study, :osv; versus=(power, flow)))

allowed = required(study, :osv, :chf, :T_wall; solve_for=power, versus=flow)

fig_allowed = plot(allowed; shade=true)

using DataFrames: DataFrame

first_met = DataFrame(table(binding(allowed)))
first_met[:, [:pump_ṁ0, :quantity, :value, :safe]]

row = last(eachrow(first_met))
sol = solve_steady(sys, [power => row.value, flow => row.pump_ṁ0])
T_hot = maximum(sol[channel.T_wall_left])

@assert row.quantity === :T_wall
@assert isapprox(T_hot, 125.0; atol=0.5)
