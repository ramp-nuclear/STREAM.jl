using Test
using STREAM
using STREAM.Studies

@isdefined(build_loop) || include("fixtures.jl")

if Base.find_package("CairoMakie") === nothing
    @warn "CairoMakie is not installed in this environment, so the figures are not tested"
else
    # What a figure must show, checked on what the extension hands to Makie: the lines and
    # layers `plot!` returns, and the plots in the axis. How a figure looks, its colors, texts
    # and positions, is not checked here.
    using CairoMakie: CairoMakie, Makie

    const FIGURES = Base.get_extension(STREAM, :STREAMMakieExt)

    # Made-up outputs over the power and the flow, so that each figure below is drawn from
    # numbers known in advance: the rise falls with the flow, and the wall does not.
    plate(power, flow) =
        (; rise=power / (4500 * flow), wall=[50.0 + power / 500 * k / 4 for k in 1:4])
    const POWERS, FLOWS = :power => [1.0e4, 2.0e4, 3.0e4, 4.0e4], :flow => [0.2, 0.3]
    const LIMITS = [:rise => at_most(20.0), :wall => at_most(90.0), :T => at_most(60.0)]
    const LABELS = [:power => Label("Power", "kW", 1e-3), :flow => Label("Flow", "kg/s"),
                    :rise => Label("Coolant rise", "K")]

    const GIVEN = given_sweep(plate, POWERS, FLOWS; limits=LIMITS, labels=LABELS)
    # The case at 30 kW and 0.2 kg/s has no result.
    const HOLED = given_sweep((p, f) -> (p, f) == (3.0e4, 0.2) ? "left out" : plate(p, f),
                              POWERS, FLOWS; limits=LIMITS, labels=LABELS)
    # The case at 20 kW and 0.2 kg/s has no result, so the rise at that flow meets its limit, at
    # 18 kW, between 10 and 30 kW.
    const ACROSS = given_sweep((p, f) -> (p, f) == (2.0e4, 0.2) ? "left out" : plate(p, f),
                               POWERS, FLOWS; limits=LIMITS, labels=LABELS)
    # The cases at the highest powers have no result, so the lines end in holes.
    const DRY = given_sweep((p, f) -> p / (4500 * f) > 25 ? "too hot" : plate(p, f), POWERS,
                            FLOWS; limits=LIMITS, labels=LABELS)

    # The lower powers at the lower flow, merged with the higher powers at the higher flow,
    # so that half the cases are in neither sweep.
    const MERGED = merge(given_sweep(plate, :power => [1.0e4, 2.0e4], :flow => [0.2];
                                     limits=LIMITS, labels=LABELS),
                         given_sweep(plate, :power => [3.0e4, 4.0e4], :flow => [0.3];
                                     limits=LIMITS, labels=LABELS))

    # A wall that heats with time at three powers, whose run at 30 kW stopped at 2 s.
    const RUNS = given_sweep((p, t) -> p == 3.0e4 && t > 2 ? "stopped" : (; wall=50 + p * t / 1e3),
                             :power => [1.0e4, 2.0e4, 3.0e4], :time => 0:4;
                             limits=LIMITS, labels=LABELS)

    const BY_POWER = collapse(GIVEN, :rise; versus=:power)
    const MAP = collapse(GIVEN, :rise; versus=(:power, :flow))
    const ALLOWED = required(GIVEN, :rise, :wall; solve_for=:power, versus=:flow)
    const OUTLET = :rise => last => Label("Outlet rise", "K")

    new_axis(; kwargs...) = Makie.Axis(Makie.Figure()[1, 1]; kwargs...)
    draw(answer; kwargs...) = Makie.plot!(new_axis(), answer; kwargs...)
    axis_of(fig) = first(filter(b -> b isa Makie.Axis, fig.content))
    legend_of(fig) = only(filter(b -> b isa Makie.Legend, fig.content))
    texts_of(fig) = [e.label[] for (_, es) in legend_of(fig).entrygroups[] for e in es]
    legend_texts(drawn) = reduce(vcat, (b.texts for b in legend_blocks(drawn)); init=String[])
    plots_of(T, ax) = filter(p -> p isa T, ax.scene.plots)
    count_of(T, ax) = length(plots_of(T, ax))

    """
        added!(layer!, ax, drawn; kwargs...) -> Vector

    The plots `layer!` adds to an axis that already holds `drawn`.
    """
    function added!(layer!, ax, drawn; kwargs...)
        before = length(ax.scene.plots)
        layer!(ax, drawn; kwargs...)
        return ax.scene.plots[(before + 1):end]
    end

    # A row of a `Required` at a flow. The swept powers are 10 to 40 kW.
    row(flow, value, safe; quantity=:rise, from=1.0e4, to=4.0e4, beyond=:none, target=20.0,
        crossings=[value], across_hole=false, gaps=Float64[]) =
        (; flow, quantity, target, value, safe, crossings, from, to, gaps, beyond, across_hole,
         lower=NaN, upper=NaN)
    wall(args...; kwargs...) = row(args...; quantity=:wall, target=90.0, kwargs...)

    """
        required_of(rows...) -> Required

    The answer of `required` that holds `rows`, for the power against the flow.
    """
    function required_of(rows...)
        quantities = Any[unique(r.quantity for r in rows)...]
        labels = Any[nothing for _ in quantities]
        return Required(GIVEN, NamedTuple[rows...], quantities, labels, :power, :flow, Pair[],
                        :nominal, 1.0)
    end
    region(rows...) = FIGURES._clear_region(draw(required_of(rows...)))

    """
        map_of(z; limit=at_most(1.5)) -> Collapsed

    A map of the matrix `z` on a grid of whole numbers, with `NaN` for a case with no result.
    """
    function map_of(z; limit=at_most(1.5))
        study = given_sweep((a, b) -> isnan(z[Int(a), Int(b)]) ? "no result" :
                                      (; z=z[Int(a), Int(b)]),
                            :a => axes(z, 1), :b => axes(z, 2); limits=[:z => limit])
        return collapse(study, :z => maximum; versus=(:a, :b))
    end
    cross((p, q)) = p[1] * q[2] - q[1] * p[2]
    area(points) = abs(sum(cross, zip(points, circshift(points, -1)))) / 2
    area(p::Makie.Polygon) = area(p.exterior) - sum(area, p.interiors; init=0.0)
    function shaded(z; limit=at_most(1.5))
        ax = new_axis()
        shade!(ax, Makie.plot!(ax, map_of(z; limit)))
        return sum(area, last(ax.scene.plots)[1][])
    end

    square(i, j) = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]
    # Two cells side by side, the second past the limit of `T`.
    const CELLS = Field(GIVEN, NamedTuple[(; quantity=:T, cell=1, value=50.0),
                                          (; quantity=:T, cell=2, value=70.0)],
                        Any[:T], Pair[], NamedTuple[], [square(0, 0), square(1, 0)],
                        (Label("Across"), Label("Along")))

    @testset "an answer with nothing to draw is an error that says so" begin
        nothing_solved = given_sweep((_, _) -> "left out", POWERS, FLOWS; limits=LIMITS)
        @test_throws "nothing to draw" Makie.plot(collapse(nothing_solved, :rise;
                                                           versus=:power))
    end

    # The lines and what tells them apart.
    @testset "a line holds its rows' values, in the units of the axes" begin
        line = first(draw(BY_POWER; color=:flow).lines)
        @test line.x ≈ [10, 20, 30, 40]
        @test line.y ≈ [r.value for r in table(BY_POWER) if r.flow == 0.2]
    end

    @testset "a parameter told apart by color has a legend entry for each value" begin
        @test length(only(legend_blocks(draw(BY_POWER; color=:flow))).elements) == 2
    end

    told_apart(drawn) = [d.attribute => d.column for d in drawn.distinctions]
    # The rise and the wall in one unit, so that they share an axis.
    same_unit = given_sweep(plate, POWERS, FLOWS; limits=LIMITS,
                            labels=[:rise => Label("Rise", "K"), :wall => Label("Wall", "K")])
    alike = collapse(same_unit, :rise, :wall; versus=:power)

    @testset "the quantity is told apart by color and the flow by line style without asking" begin
        @test told_apart(draw(alike)) == [:color => :quantity, :linestyle => :flow]
    end

    @testset "a parameter named on color leaves the line style to the quantity" begin
        @test told_apart(draw(alike; color=:flow)) ==
              [:color => :flow, :linestyle => :quantity]
    end

    @testset "a parameter on col is not told apart on the lines" begin
        @test :flow ∉ last.(told_apart(draw(alike; col=:flow)))
    end

    @testset "quantities of different units on one axis are an error" begin
        @test_throws "different units" draw(collapse(GIVEN, :rise, :wall; versus=:power))
    end

    # Six flows, more than the look has line styles.
    many = collapse(given_sweep(plate, :power => [1.0e4], :flow => 0.2:0.02:0.3;
                                limits=LIMITS), :rise; versus=:power)

    @testset "a parameter with more values than line styles is told apart by color" begin
        @test length(unique(l.color for l in draw(many).lines)) == 6
    end

    @testset "lines told apart by color take the look's line styles in turn" begin
        styles = look().linestyles
        @test [l.linestyle for l in draw(many).lines] == styles[mod1.(1:6, length(styles))]
    end

    @testset "two flows told apart by color differ in line style" begin
        @test allunique(l.linestyle for l in draw(BY_POWER).lines)
    end

    @testset "lines told apart by color are solid when color_linestyles is [:solid]" begin
        @test all(l -> l.linestyle === :solid, draw(many; color_linestyles=[:solid]).lines)
    end

    @testset "a line style given to the lines layer wins over the one that goes with color" begin
        ax = new_axis()
        Makie.plot!(ax, many; lines=(; linestyle=:solid))
        @test allequal(p.linestyle[] for p in plots_of(Makie.Lines, ax))
    end

    @testset "the colors and the line styles of a parameter share one legend block" begin
        @test length(legend_blocks(draw(many))) == 1
    end

    @testset "asking line styles to tell apart more values than they have is an error" begin
        @test_throws "flow has 6 values" draw(many; linestyle=:flow)
    end

    # Panels, and the keywords of plot.
    @testset "col gives each of its values a panel" begin
        fig = Makie.plot(BY_POWER; col=:flow)
        @test count(b -> b isa Makie.Axis, fig.content) == 2
    end

    @testset "the panels share one legend" begin
        fig = Makie.plot(BY_POWER; col=:flow)
        @test count(b -> b isa Makie.Legend, fig.content) == 1
    end

    @testset "a value with no result at all keeps its panel" begin
        slow_left_out = given_sweep((p, f) -> f == 0.2 ? "left out" : plate(p, f), POWERS,
                                    FLOWS; limits=LIMITS)
        fig = Makie.plot(collapse(slow_left_out, :rise; versus=:power); col=:flow)
        @test count(b -> b isa Makie.Axis, fig.content) == 2
    end

    @testset "a profile at several values of a parameter has a line for each" begin
        drawn = draw(profile(GIVEN, :wall; at=[:power => [1.0e4, 4.0e4], :flow => 0.3]))
        @test [first(l.rows).power for l in drawn.lines] == [1.0e4, 4.0e4]
    end

    @testset "the title leaves out a parameter at several values" begin
        fig = Makie.plot(profile(GIVEN, :wall; at=[:power => [1.0e4, 4.0e4], :flow => 0.3]))
        @test axis_of(fig).title[] == "Flow = 0.3 kg/s"
    end

    @testset "the title says what an answer is taken over" begin
        fig = Makie.plot(collapse(GIVEN, :rise; versus=:power, over=:flow => maximum))
        @test axis_of(fig).title[] == "max over Flow from 0.2 to 0.3 kg/s"
    end

    @testset "the title says an answer is the worst over a parameter given alone" begin
        fig = Makie.plot(collapse(GIVEN, :rise; versus=:power, over=:flow))
        @test axis_of(fig).title[] == "worst over Flow from 0.2 to 0.3 kg/s"
    end

    @testset "the line of a run that stopped early ends at its last time" begin
        line = last(draw(collapse(RUNS, :wall; versus=:time)).lines)
        @test line.x[findall(!isnan, line.y)] == [0, 1, 2]
    end

    @testset "drawing a required answer with no versus says $what" for (what, study, message) in (
        ("to pass it, with a parameter left", GIVEN, "pass versus to required"),
        ("to plot the curve, with none left", given_sweep(p -> plate(p, 0.2), POWERS;
                                                         limits=LIMITS, labels=LABELS),
         "plot the collapse of the same quantity versus Power"),
    )
        @test_throws message Makie.plot(required(study, :rise; solve_for=:power))
    end

    @testset "a map at some values of a parameter has no case without a result" begin
        some = collapse(GIVEN, :rise; versus=(:power, :flow), at=:power => [1.0e4, 4.0e4])
        @test !any(isnan, draw(some).z)
    end

    @testset "the limit is drawn unless limit is false" begin
        @test count_of(Makie.HLines, axis_of(Makie.plot(BY_POWER))) == 1
        @test count_of(Makie.HLines, axis_of(Makie.plot(BY_POWER; limit=false))) == 0
    end

    shadings(; kwargs...) = count_of(Makie.Poly, axis_of(Makie.plot(BY_POWER; kwargs...)))

    @testset "the unsafe side is shaded only when asked" begin
        @test shadings() == 0
        @test shadings(; shade=true) == 1
    end

    @testset "changes given to a layer that is not drawn without asking draw it" begin
        @test shadings(; shade=(; alpha=0.2)) == 1
    end

    @testset "visible=false among the changes of a layer leaves it out" begin
        @test shadings(; shade=(; alpha=0.2, visible=false)) == 0
    end

    @testset "a figure is drawn with the look it is given" begin
        @test shadings(; look=Look(; shade=true)) == 1
    end

    @testset "a keyword of plot changes the look it is given" begin
        @test shadings(; look=Look(; shade=true), shade=false) == 0
    end

    @testset "a color given to limit! is drawn as the same color given to plot is" begin
        ax = new_axis()
        added = added!(limit!, ax, Makie.plot!(ax, alike); color=:red)
        given = plots_of(Makie.HLines, axis_of(Makie.plot(alike; limit=(; color=:red))))
        @test length(added) == length(given) == 2
        @test allequal(p.color[] for p in [added; given])
    end

    @testset "a layer added to an axis is drawn with the look of what it is added to" begin
        ax = new_axis()
        limit = only(added!(limit!, ax, Makie.plot!(ax, BY_POWER; limit=(; linewidth=5))))
        @test limit.linewidth[] == 5
    end

    @testset "lines=false leaves the lines out" begin
        bare = Makie.plot(BY_POWER; lines=false, crossing=false)
        @test count_of(Makie.Lines, axis_of(bare)) == 0
    end

    @testset "a NamedTuple changes the attributes of its layer" begin
        wide = axis_of(Makie.plot(BY_POWER; lines=(; linewidth=7), crossing=false))
        @test all(p -> p.linewidth[] == 7, plots_of(Makie.Lines, wide))
    end

    @testset "axis attributes replace those the answer writes" begin
        @test axis_of(Makie.plot(BY_POWER; axis=(; title="Mine"))).title[] == "Mine"
    end

    # The size of a figure and of its axes, once Makie has laid it out.
    function laid_out(fig)
        Makie.colorbuffer(fig)
        return fig
    end
    width_height(scene) = Tuple(Makie.widths(scene.viewport[]))
    shape(ax) = /(width_height(ax.scene)...)
    with_and_without_legend(; legend=true) =
        [laid_out(Makie.plot(BY_POWER; legend=given)) for given in (legend, false)]

    @testset "a legend at the right leaves the axes their size" begin
        with, without = with_and_without_legend()
        @test width_height(axis_of(with).scene) == width_height(axis_of(without).scene)
    end

    @testset "a legend at the right widens the figure" begin
        with, without = with_and_without_legend()
        @test first(width_height(with.scene)) > first(width_height(without.scene))
    end

    @testset "a legend at the bottom leaves the figure its width" begin
        with, without = with_and_without_legend(; legend=(; position=:bottom))
        @test first(width_height(with.scene)) == first(width_height(without.scene))
    end

    @testset "a legend at the bottom lengthens the figure" begin
        with, without = with_and_without_legend(; legend=(; position=:bottom))
        @test last(width_height(with.scene)) > last(width_height(without.scene))
    end

    # Without a size, a figure is resized to fit its axes and its legend.
    @testset "a figure given a size is not resized to fit what it holds" begin
        fig = laid_out(Makie.plot(BY_POWER; figure=(; size=(600, 360))))
        @test width_height(fig.scene) == (600, 360)
    end

    @testset "the axes of a figure given a size keep the look's shape" begin
        fig = laid_out(Makie.plot(BY_POWER; figure=(; size=(600, 360))))
        @test shape(axis_of(fig)) ≈ /(look().size.lines...) rtol = 0.01
    end

    # A wide figure with a short legend, of one entry for each of two flows, under its axes.
    function axes_width_over_legend(; kwargs...)
        fig = laid_out(Makie.plot(BY_POWER; figure=(; size=(600, 360)), limit=false,
                                  crossing=false, legend=(; position=:bottom, kwargs...)))
        return first(width_height(axis_of(fig).scene))
    end

    # A legend that tells the layout its width makes the column it is in as narrow as
    # itself, and the axes with it. Under the axes of a figure given a size it does not tell
    # its width, unless `tellwidth=true` asks for it.
    @testset "a short legend under the axes of a figure given a size does not narrow them" begin
        @test axes_width_over_legend() == axes_width_over_legend(; tellwidth=false)
        @test axes_width_over_legend() > axes_width_over_legend(; tellwidth=true)
    end

    @testset "every panel has the look's shape" begin
        fig = laid_out(Makie.plot(BY_POWER; col=:flow))
        panels = filter(b -> b isa Makie.Axis, fig.content)
        @test all(ax -> shape(ax) ≈ /(look().size.panel...), panels)
    end

    # The rows and the columns of the figure's grid the legend takes.
    function place(fig)
        (; rows, cols) = legend_of(fig).layoutobservables.gridcontent[].span
        return (; rows, cols)
    end

    @testset "a map's legend is $where with position $position" for (where, position, at) in (
        ("at the right of the color bar", :right, (; rows=1:1, cols=3:3)),
        ("under the axes", :bottom, (; rows=2:2, cols=1:2)),
        ("inside the axis", :lt, (; rows=1:1, cols=1:1)),
    )
        @test place(Makie.plot(MAP; legend=(; position))) == at
    end

    @testset "a $name's legend is under it without a position" for (name, answer) in (
        ("map", MAP), ("field", CELLS))
        @test place(Makie.plot(answer)).rows == 2:2
    end

    @testset "a figure of lines has its legend at the right without a position" begin
        @test place(Makie.plot(BY_POWER)) == (; rows=1:1, cols=2:2)
    end

    @testset "an axis shared by several quantities is labelled with their unit alone" begin
        @test axis_of(Makie.plot(alike)).ylabel[] == "K"
    end

    @testset "the axis of one quantity is labelled with its name and unit" begin
        @test axis_of(Makie.plot(BY_POWER)).ylabel[] == "max Coolant rise [K]"
    end

    # A sweep declared with no limits and no labels.
    bare = collapse(given_sweep(plate, POWERS, FLOWS), :rise => last; versus=:power)

    @testset "an axis with no label declared is named by its parameter or quantity" begin
        ax = axis_of(Makie.plot(bare))
        @test (ax.xlabel[], ax.ylabel[]) == ("power", "last rise")
    end

    @testset "a quantity with no limit declared gets no limit line" begin
        @test count_of(Makie.HLines, axis_of(Makie.plot(bare))) == 0
    end

    # A wall temperature in `n` cells, at two powers.
    function cells_of(n; kwargs...)
        study = given_sweep(p -> (; wall=p .* (1:n)), :power => [1.0, 2.0])
        return profile(study, :wall; kwargs...)
    end
    xticks(fig) = axis_of(laid_out(fig)).xaxis.tickvalues[]

    @testset "an axis that counts cells has only whole-number ticks" for (n, ticks) in (
        (2, 1:2), (4, 1:4), (12, 2:2:12), (30, 5:5:30), (120, 20:20:120))
        @test xticks(Makie.plot(cells_of(n))) == ticks
    end

    @testset "an axis of positions has the ticks Makie chooses" begin
        fig = Makie.plot(cells_of(12; along=range(0.05, 0.55; length=12)))
        @test axis_of(fig).xticks[] === Makie.automatic
    end

    @testset "ticks given to plot win over those that count cells" begin
        @test xticks(Makie.plot(cells_of(12); axis=(; xticks=[1.5, 6.5]))) == [1.5, 6.5]
    end

    @testset "the legend's entries of a figure at twice the scale are twice as large" begin
        twice = legend_of(Makie.plot(BY_POWER; scale=2))
        @test collect(twice.patchsize[]) ≈ collect(2 .* look().legend.patchsize)
    end

    half(; kwargs...) = axis_of(Makie.plot(BY_POWER; scale=0.5, kwargs...))

    @testset "the text of a figure at half the scale is half as large" begin
        @test half().xlabelsize[] ≈ FIGURES.BASE_FONTSIZE / 2
    end

    @testset "the lines of a figure at half the scale are half as wide" begin
        widths = [p.linewidth[] for p in plots_of(Makie.Lines, half(; crossing=false))]
        @test all(≈(look().lines.linewidth / 2), widths)
    end

    @testset "the marks of a figure at half the scale are half as large" begin
        dots = filter(p -> p isa Makie.Scatter && length(p[1][]) == 1, half().scene.plots)
        @test !isempty(dots) &&
              all(p -> all(≈(look().crossing.markersize / 2), p.markersize[]), dots)
    end

    @testset "a line width given to plot is for a scale of 1, as the look's is" begin
        given = half(; crossing=false, lines=(; linewidth=7))
        @test all(p -> p.linewidth[] ≈ 3.5, plots_of(Makie.Lines, given))
    end

    @testset "the $what of the axes of a figure at half the scale are half as $how" for
        (what, attribute, how) in (("spines", :spinewidth, "wide"),
                                   ("ticks", :xticksize, "long"),
                                   ("ticks", :xtickwidth, "wide"),
                                   ("grid lines", :xgridwidth, "wide"))
        @test getproperty(half(), attribute)[] ≈ look().axis[attribute] / 2
    end

    @testset "the color bar of a map at half the scale is half as wide" begin
        fig = Makie.plot(MAP; scale=0.5)
        bar = only(filter(b -> b isa Makie.Colorbar, fig.content))
        @test bar.size[] ≈ look().colorbar.size / 2
    end

    @testset "a font size given to a layer is for a scale of 1 too" begin
        ax = new_axis()
        drawn = Makie.plot!(ax, BY_POWER; scale=0.5)
        label = only(filter(p -> p isa Makie.Text,
                            added!(limit!, ax, drawn; inline=true, fontsize=10)))
        @test label.fontsize[] == 5
    end

    @testset "a font size given to the figure sizes the text and not the lines" begin
        ax = axis_of(Makie.plot(BY_POWER; figure=(; fontsize=20), crossing=false))
        @test ax.xlabelsize[] == 20
        @test all(p -> p.linewidth[] ≈ look().lines.linewidth, plots_of(Makie.Lines, ax))
    end

    # One case at the highest power and flow, alone in its figure, so that its points are
    # marked.
    hottest = profile(GIVEN, :wall; at=[:flow => 0.3, :power => 4.0e4])

    @testset "a marker size given to the lines sizes the marks on them" begin
        ax = new_axis()
        Makie.plot!(ax, hottest; lines=(; markersize=3))
        @test all(p -> all(==(3), p.markersize[]), plots_of(Makie.Scatter, ax))
    end

    @testset "the legend draws its lines as wide as the lines are drawn" begin
        entries = only(legend_blocks(draw(BY_POWER; lines=(; linewidth=7)))).elements
        @test all(e -> e.linewidth[] == 7, entries)
    end

    @testset "the legend draws its lines in a line style given to the lines" begin
        entries = only(legend_blocks(draw(BY_POWER; lines=(; linestyle=:dot)))).elements
        @test all(e -> e.linestyle[] === :dot, entries)
    end

    @testset "the legend draws its markers as large as the lines' marks" begin
        entries = only(legend_blocks(draw(BY_POWER; marker=:flow,
                                          lines=(; markersize=3)))).elements
        @test all(e -> e.markersize[] == 3, entries)
    end

    narrow_bottom(answer) = laid_out(Makie.plot(answer; scale=8 / 13,
                                                figure=(; size=(241, 250)),
                                                legend=(; position=:bottom)))

    @testset "a legend at the bottom puts the entries of a block side by side where they fit" begin
        @test legend_of(Makie.plot(BY_POWER; legend=(; position=:bottom))).nbanks[] == 2
    end

    # The six flows of `many` are one block, laid out in `nbanks` columns: 6 is all of them
    # in one row, which is wider than this figure, and 1 is one under the other.
    @testset "a legend at the bottom of a narrow figure wraps the entries of a block" begin
        @test 1 < legend_of(narrow_bottom(many)).nbanks[] < 6
    end

    @testset "a legend at the bottom of a narrow figure lies inside it" begin
        fig = narrow_bottom(many)
        box = legend_of(fig).layoutobservables.computedbbox[]
        @test minimum(box)[1] >= 0 && maximum(box)[1] <= first(width_height(fig.scene))
    end

    @testset "$what is an error that names it" for (what, message, call) in (
        ("a layer keyword the layer does not take",
         "shade has no alhpa; it takes color, alpha",
         () -> Makie.plot(BY_POWER; shade=(; alhpa=1))),
        ("a keyword no layer takes", "the look has no shde",
         () -> Makie.plot(BY_POWER; shde=true)),
        ("a keyword of lines given to a map", "takes no color",
         () -> Makie.plot(MAP; color=:flow)),
        ("leaving out the body of a map", "not false", () -> Makie.plot(MAP; contour=false)),
        ("a layer given a value it cannot take", "not :red",
         () -> Makie.plot(BY_POWER; limit=:red)),
        ("an entry the look does not have", "the look has no shde",
         () -> Look(; shde=(; alpha=1))),
    )
        @test_throws message call()
    end

    @testset "a figure of lines has a grid, and a map has none" for (answer, grid) in (
        (BY_POWER, true), (MAP, false))
        ax = axis_of(Makie.plot(answer))
        @test ax.xgridvisible[] == ax.ygridvisible[] == grid
    end

    @testset "the look's axis entry turns off the grid of a figure of lines" begin
        gridless = Look(; axis=(; xgridvisible=false, ygridvisible=false))
        ax = axis_of(Makie.plot(BY_POWER; look=gridless))
        @test !ax.xgridvisible[] && !ax.ygridvisible[]
    end

    @testset "an axis attribute given to plot wins over the look's axis entry" begin
        gridless = Look(; axis=(; xgridvisible=false))
        ax = axis_of(Makie.plot(BY_POWER; look=gridless, axis=(; xgridvisible=true)))
        @test ax.xgridvisible[]
    end

    @testset "a change to one keyword of an entry keeps its other keywords" begin
        changed = Look(; limit=(; linewidth=5))
        @test changed.limit == merge(look().limit, (; linewidth=5))
    end

    @testset "a change to one entry of a look keeps its other entries" begin
        changed = Look(; limit=(; linewidth=5), ink="black")
        @test changed.ink == "black"
        @test changed.shade == look().shade
    end

    @testset "a look made from another changes that one, not the session's" begin
        slide = Look(; scale=1.5)
        @test Look(slide; ink="black").scale == 1.5
    end

    @testset "look! changes the look later figures start from, and a saved look puts it back" begin
        saved = look()
        look!(; shade=true)
        try
            @test shadings() == 1
        finally
            look!(saved)  # the tests that follow start from the session's look
        end
        @test look() === saved
    end

    # Limits, and the side of them that is shaded.
    @testset "a limit declared in the sweep is drawn on a $name" for (name, answer, at) in (
        ("profile of its quantity", profile(GIVEN, :wall; at=[:flow => 0.3]), 90),
        ("curve of the quantity, reduced by its limit", BY_POWER, 20),
        ("curve of another reduction of the quantity", collapse(GIVEN, :wall => last;
                                                                versus=:power), 90),
    )
        ax = axis_of(Makie.plot(answer))
        @test only(plots_of(Makie.HLines, ax))[1][] == at
    end

    @testset "a result with a label of its own gets no limit line" begin
        position = collapse(GIVEN, :wall => argmax => Label("Hottest cell"); versus=:power)
        @test count_of(Makie.HLines, axis_of(Makie.plot(position))) == 0
    end

    @testset "the axis of a result with a label of its own is named by that label" begin
        position = collapse(GIVEN, :wall => argmax => Label("Hottest cell"); versus=:power)
        @test occursin("Hottest cell", axis_of(Makie.plot(position)).ylabel[])
    end

    @testset "the title of a required figure names a result by its own label" begin
        asked = required(GIVEN, OUTLET; equals=12.0, solve_for=:power, versus=:flow)
        @test occursin("Outlet rise", axis_of(Makie.plot(asked)).title[])
    end

    @testset "the legend names each result by its own label" begin
        both = collapse(GIVEN, OUTLET, :wall => last => Label("Outlet wall", "K");
                        versus=:power, at=:flow => 0.2)
        @test "Outlet rise" in legend_texts(draw(both))
    end

    @testset "shading $what, which has no limit, is an error that says so" for
        (what, answer) in (
        ("a required answer with a label of its own",
         required(GIVEN, OUTLET; equals=12.0, solve_for=:power, versus=:flow)),
        ("a position",
         collapse(GIVEN, :wall => argmax => Label("Hottest cell"); versus=:power)),
    )
        @test_throws "nothing drawn has a limit" Makie.plot(answer; shade=true)
    end

    ishatched(p) = p isa Union{Makie.Poly,Makie.Band} && p.color[] isa Makie.AbstractPattern
    hatched(answer; kwargs...) =
        filter(ishatched, axis_of(laid_out(Makie.plot(answer; kwargs...))).scene.plots)

    # Whether a filled plot, or the shape it fills, covers a point of the axis.
    covers(fill::Makie.Poly, point) = covers(fill[1][], point)
    covers(fill::Makie.Band, point) =
        covers(Makie.Polygon([fill[1][]; reverse(fill[2][])]), point)
    covers(shapes::Vector, point) = any(shape -> covers(shape, point), shapes)
    covers(shape, point) = any(triangle -> Makie.Point2f(point) in triangle,
                               Makie.GeometryBasics.triangle_mesh(shape))

    # A point on each side of the limit, in the units of the axes. Powers are in kW.
    for (name, answer, unsafe, safe) in (
        ("profile", profile(GIVEN, :wall; at=[:flow => 0.3]), (2.5, 95), (2.5, 85)),
        ("curve", BY_POWER, (25, 21), (25, 19)),
        ("map", MAP, (35, 0.25), (15, 0.25)),
        ("map with holes", collapse(DRY, :rise; versus=(:power, :flow)), (19.5, 0.205),
         (12, 0.25)),
        ("required answer", ALLOWED, (0.25, 19.5), (0.25, 18.5)),
        ("binding answer", binding(ALLOWED), (0.25, 19.5), (0.25, 18.5)),
        ("field", CELLS, (1.5, 0.5), (0.5, 0.5)),
    )
        @testset "shade=true hatches the unsafe side of a $name and not the safe side" begin
            fills = hatched(answer; shade=true)
            @test any(fill -> covers(fill, unsafe), fills)
            @test !any(fill -> covers(fill, safe), fills)
        end

        @testset "nothing is hatched on a $name without shade=true" begin
            @test isempty(hatched(answer))
        end
    end

    # Every cell of the merged map has a case with no result at a corner.
    @testset "nothing is hatched on a map with no cell solved at all its corners" begin
        @test isempty(hatched(collapse(MERGED, :rise; versus=(:power, :flow)); shade=true))
    end

    @testset "the shading of a limit is on its unsafe side" for (limit, edges) in (
        (at_most(20.0), (20, 50)), (at_least(20.0), (0, 20)))
        study = given_sweep(plate, POWERS, FLOWS; limits=[:rise => limit])
        ax = new_axis(; limits=(nothing, (0, 50)))
        box = only(added!(shade!, ax, Makie.plot!(ax, collapse(study, :rise => maximum;
                                                               versus=:power))))[1][]
        @test (minimum(box)[2], maximum(box)[2]) == edges
    end

    @testset "a crossing is marked where the curve meets its limit" begin
        ax = new_axis()
        marks = filter(p -> p isa Makie.Scatter,
                       added!(crossings!, ax, Makie.plot!(ax, BY_POWER)))
        @test [only(p[1][]) for p in marks] ≈ [Makie.Point2f(18, 20), Makie.Point2f(27, 20)]
    end

    # The points a figure of lines marks, other than those on the lines: the crossings.
    marks(fig) = count(p -> p isa Makie.Scatter && length(p[1][]) == 1, axis_of(fig).scene.plots)

    @testset "a curve's crossings are marked without asking" begin
        @test marks(Makie.plot(BY_POWER)) == 2
    end

    written(crossing) = filter(p -> p isa Makie.Text,
                               axis_of(Makie.plot(BY_POWER; crossing)).scene.plots)

    @testset "a crossing's value is not written unless asked" begin
        @test isempty(written(true))
    end

    @testset "label=true writes the value at each crossing" begin
        @test [only(p.text[]) for p in written((; label=true))] == ["18", "27"]
    end

    @testset "crossing=false leaves the crossings out" begin
        @test marks(Makie.plot(BY_POWER; crossing=false)) == 0
    end

    @testset "a profile's crossings are marked only when asked" begin
        hot = profile(GIVEN, :wall; at=[:flow => 0.3, :power => 4.0e4])
        @test marks(Makie.plot(hot)) == 0
        @test marks(Makie.plot(hot; crossing=true)) == 1
        @test marks(Makie.plot(hot; crossing=(; linewidth=3))) == 1
    end

    """
        circles(answer) -> (; places, texts)

    Where `across_hole!` puts its circles on the figure of `answer`, and its legend entries.
    """
    function circles(answer)
        ax = new_axis()
        drawn = Makie.plot!(ax, answer)
        marks = added!(across_hole!, ax, drawn)
        return (; places=[only(m[1][]) for m in marks], texts=legend_texts(drawn))
    end
    slow(study) = collapse(study, :rise; versus=:power, at=:flow => 0.2)
    allowed_across = required(ACROSS, :rise; solve_for=:power, versus=:flow)

    @testset "across_hole marks $what read across a case with no result" for
        (what, answer, place) in (("a crossing", slow(ACROSS), (18, 20)),
                                  ("a required value", allowed_across, (0.2, 18)))
        @test only(circles(answer).places) ≈ Makie.Point2d(place)
        @test last(circles(answer).texts) == "read across a case\nwith no result"
    end

    @testset "across_hole does not mark a crossing between two solved cases" begin
        @test isempty(circles(slow(HOLED)).places)
    end

    for (what, answer) in (("crossing", slow(ACROSS)),
                           ("required value", required(ACROSS, :rise, :wall; solve_for=:power,
                                                       versus=:flow)))
        @testset "a $what read across a case with no result has a filled dot" begin
            dots = plots_of(Makie.Scatter, axis_of(Makie.plot(answer)))
            @test !any(p -> Makie.to_color(p.color[]) == Makie.to_color(:white), dots)
        end

        @testset "the legend says a $what is read across only with across_hole" begin
            says(fig) = any(contains("read across"), texts_of(fig))
            @test !says(Makie.plot(answer))
            @test says(Makie.plot(answer; across_hole=true))
        end
    end

    # Cases with no result.
    @testset "a case with no result leaves no point on its line" begin
        slow, fast = draw(collapse(HOLED, :rise; versus=:power)).lines
        @test isnan.(slow.y) == [false, false, true, false]
        @test !any(isnan, fast.y)
    end

    # At 0.2 kg/s the case at 30 kW has no result. The lines themselves have four points, so
    # the one line of two points is the bridge.
    @testset "the bridge joins the solved cases before and after a case with no result" begin
        ax = axis_of(Makie.plot(collapse(HOLED, :rise; versus=:power); crossing=false))
        bridge = only(filter(p -> length(p[1][]) == 2, plots_of(Makie.Lines, ax)))
        @test first.(bridge[1][]) ≈ [20, 40]
    end

    @testset "bridge=false draws no bridge" begin
        ax = axis_of(Makie.plot(collapse(HOLED, :rise; versus=:power); bridge=false,
                                crossing=false))
        @test isempty(filter(p -> length(p[1][]) == 2, plots_of(Makie.Lines, ax)))
    end

    @testset "a plain bridge runs the line through the solved points" begin
        through = draw(collapse(HOLED, :rise; versus=:power); bridge=(; plain=true))
        @test first(through.lines).x ≈ [10, 20, 40]
        @test !any(isnan, first(through.lines).y)
    end

    @testset "a plain bridge adds nothing to the legend" begin
        through = draw(collapse(HOLED, :rise; versus=:power); bridge=(; plain=true))
        @test isempty(through.notes)
    end

    @testset "a line that ends in cases with no result ends at its last solved case" begin
        @test all(l -> isnan(last(l.y)), draw(collapse(DRY, :rise; versus=:power)).lines)
    end

    @testset "no bridge is drawn past the last solved case" begin
        ax = new_axis()
        drawn = Makie.plot!(ax, collapse(DRY, :rise; versus=:power))
        @test count_of(Makie.Lines, ax) == length(drawn.lines)
    end

    # The region the shading of a required answer leaves clear.
    @testset "the clear region ends at the lowest limit, where the safe side is below" begin
        below = region(row(0.2, 3.0e4, :below), wall(0.2, 2.0e4, :below),
                       row(0.3, 3.0e4, :below), wall(0.3, 2.5e4, :below))
        @test below.high == [20.0, 25.0]
    end

    @testset "the clear region starts at the highest limit, where the safe side is above" begin
        above = region(row(0.2, 3.0e4, :above), wall(0.2, 2.0e4, :above),
                       row(0.3, 1.5e4, :above), wall(0.3, 2.0e4, :above))
        @test above.low == [30.0, 20.0]
    end

    @testset "a clear region safe $side ends at the end of the sweep" for (side, edge, at) in (
        (:below, :low, 10.0), (:above, :high, 40.0))
        clear = region(row(0.2, 3.0e4, side), row(0.3, 2.0e4, side))
        @test clear[edge] == [at, at]
    end

    @testset "the values of solve_for below the swept range are shaded" begin
        ax = new_axis(; limits=(nothing, (0, 50)))
        drawn = Makie.plot!(ax, required_of(row(0.2, 3.0e4, :below), row(0.3, 2.0e4, :below)))
        bands = filter(p -> p isa Makie.Band, added!(shade!, ax, drawn))
        below = only(filter(b -> all(p -> last(p) == 0, b[1][]), bands))
        @test last.(below[2][]) ≈ [10, 10]
    end

    @testset "nothing is shaded past the first and the last value of versus swept" begin
        ax = new_axis(; limits=((0, 1), nothing))
        answer = required_of(row(0.2, NaN, :nowhere), row(0.3, 2.0e4, :below),
                             row(0.4, NaN, :nowhere))
        boxes = [p[1][] for p in added!(shade!, ax, Makie.plot!(ax, answer))]
        @test minimum(b -> minimum(b)[1], boxes) ≈ 0.2
        @test maximum(b -> maximum(b)[1], boxes) ≈ 0.4
    end

    @testset "the axis of versus on a required figure reaches past the values swept" begin
        low, high = extrema(axis_of(laid_out(Makie.plot(ALLOWED; shade=true))).finallimits[])
        @test first(low) < 0.2 && first(high) > 0.3
    end

    @testset "the legend of a required answer's shading says it is unsafe or not known" begin
        drawn = draw(required_of(row(0.2, 3.0e4, :below), row(0.3, 2.0e4, :below)))
        shade!(new_axis(), drawn)
        @test only(legend_texts(drawn)) == "unsafe\nor not known"
    end

    @testset "nothing is clear where a quantity is safe nowhere" begin
        nowhere = region(row(0.2, 3.0e4, :below), row(0.3, 3.0e4, :below),
                         wall(0.3, NaN, :nowhere))
        @test isnan(last(nowhere.low)) && isnan(last(nowhere.high))
    end

    @testset "what is shaded is not known to be unsafe past the end of the sweep" begin
        ends = region(row(0.2, 3.0e4, :below), wall(0.2, 2.0e4, :below),
                      row(0.3, 3.0e4, :below), wall(0.3, NaN, :nowhere))
        @test !ends.known
    end

    @testset "what is shaded is known to be unsafe where every quantity is safe nowhere" begin
        @test region(row(0.2, NaN, :nowhere), wall(0.3, NaN, :nowhere)).known
    end

    # A second value of versus, which shading needs, and which is clear below 20 kW.
    at(rows...) = region(rows..., row(0.9, 2.0e4, :below))

    @testset "nothing is clear where a quantity has no case solved" begin
        unsolved = at(row(0.2, 2.0e4, :below), wall(0.2, NaN, :unsolved; from=NaN, to=NaN))
        @test isnan(first(unsolved.high))
    end

    @testset "where a quantity has no case solved, the shading is not known to be unsafe" begin
        unsolved = at(row(0.2, 2.0e4, :below), wall(0.2, NaN, :unsolved; from=NaN, to=NaN))
        @test !unsolved.known
    end

    @testset "nothing is clear where a quantity meets its limit more than once" begin
        @test isnan(first(at(row(0.2, 2.0e4, :mixed)).high))
    end

    @testset "a quantity solved over a shorter range clears only that range" begin
        short = at(row(0.2, 3.5e4, :below), wall(0.2, NaN, :everywhere; to=3.0e4))
        @test first(short.high) == 30.0
    end

    @testset "past the range a quantity was solved over, the shading is not known" begin
        short = at(row(0.2, 3.5e4, :below), wall(0.2, NaN, :everywhere; to=3.0e4))
        @test !short.known
    end

    @testset "the lowest values with no result are not clear" begin
        late = at(row(0.2, 3.5e4, :below; from=3.0e4))
        @test late.low == [30.0, 10.0]
    end

    @testset "where the lowest values have no result, the shading is not known" begin
        @test !at(row(0.2, 3.5e4, :below; from=3.0e4)).known
    end

    """
        clear_of(solved, limit) -> NamedTuple

    The clear region of the shading of `required` for `:y = p * q`, over `p = 1, ..., 5` at
    `q = 1, 2`, where the cases at `p` with `solved(p)` false have no result.
    """
    function clear_of(solved, limit)
        study = given_sweep((p, q) -> solved(p) ? (; y=p * q) : "left out", :p => 1:5,
                            :q => [1.0, 2.0]; limits=[:y => limit])
        return FIGURES._clear_region(draw(required(study, :y; solve_for=:p, versus=:q)))
    end

    @testset "a value with no result inside the solved range is shaded" begin
        @test clear_of(!=(3), at_most(100.0)).high == [2.0, 2.0]
    end

    @testset "a value with no result below where the limit is met is shaded" begin
        @test clear_of(!=(2), at_most(4.0)).high == [1.0, 1.0]
    end

    @testset "safe above, a value with no result is shaded with those below it" begin
        @test clear_of(!=(4), at_least(2.0)).low == [5.0, 5.0]
    end

    @testset "the edge of the shading does not move when the axis is zoomed" begin
        ax = new_axis(; limits=(nothing, (25, 35)))
        answer = required_of(row(0.2, 1.2e4, :below), row(0.3, 3.8e4, :below))
        drawn = Makie.plot!(ax, answer)
        bands = filter(p -> p isa Makie.Band, added!(shade!, ax, drawn))
        above = only(filter(b -> all(p -> last(p) == 35, b[2][]), bands))
        @test last.(above[1][]) ≈ [12, 38]
    end

    @testset "a strip beside a value with nothing safe is shaded whole" begin
        ax = new_axis()
        answer = required_of(row(0.2, NaN, :nowhere), row(0.3, 3.8e4, :below))
        drawn = Makie.plot!(ax, answer)
        shading = added!(shade!, ax, drawn)
        boxes = [p[1][] for p in shading if p isa Makie.Poly]
        @test Makie.widths(only(filter(b -> minimum(b)[1] ≈ 0.2, boxes)))[1] ≈ 0.1
        @test !any(p -> p isa Makie.Band, shading)
    end

    @testset "shading quantities safe on opposite sides is an error" begin
        @test_throws "opposite sides" region(row(0.2, 2.0e4, :above),
                                             row(0.3, 2.0e4, :below))
    end

    @testset "shading a required answer at one value of versus is an error" begin
        @test_throws "at least two values" region(row(0.2, 2.0e4, :below))
    end

    @testset "the shading of a target that is not the limit is not called unsafe" begin
        target = draw(required_of(row(0.2, 2.0e4, :below; target=30.0),
                                  row(0.3, 2.0e4, :below; target=30.0)))
        shade!(new_axis(), target)
        @test !any(contains("unsafe"), legend_texts(target))
    end

    # The marks of a required answer where a limit is not met once.
    @testset "a row that is $safe with no crossing is marked at the end it lies past" for
        (safe, beyond, end_) in ((:everywhere, :above, 40), (:everywhere, :below, 10),
                                 (:everywhere, :none, 40), (:nowhere, :none, 40),
                                 (:unknown, :none, 40))
        ax = new_axis()
        answer = required_of(row(0.2, NaN, safe; beyond), row(0.3, NaN, :unsolved))
        drawn = Makie.plot!(ax, answer)
        @test only(only(added!(unmet!, ax, drawn))[1][]) ≈ Makie.Point2f(0.2, end_)
    end

    mixed = required_of(row(0.2, 1.5e4, :mixed; crossings=[1.5e4, 2.5e4, 3.5e4]),
                        row(0.3, 2.0e4, :below))

    @testset "a limit met more than once leaves no point on the line" begin
        @test isequal(only(draw(mixed).lines).y, [NaN, 20.0])
    end

    @testset "a limit met more than once is marked at each crossing" begin
        ax = new_axis()
        marks = added!(unmet!, ax, Makie.plot!(ax, mixed))
        @test last.(only(marks)[1][]) ≈ [15, 25, 35]
    end

    # The answer of binding.
    @testset "the answer of binding is one line" begin
        @test length(draw(binding(ALLOWED)).lines) == 1
    end

    @testset "the legend of the answer of binding names each quantity that binds" begin
        names = Dict(:rise => "Coolant rise", :wall => "wall")
        binds = unique(names[r.quantity] for r in table(binding(ALLOWED)))
        @test length(binds) == 2
        @test legend_texts(draw(binding(ALLOWED))) == binds
    end

    # Maps and fields.
    @testset "the shaded part of a map is where the limit is passed" begin
        # An unsafe ring around a safe middle, on a 6 by 5 grid with one corner missing.
        z = [max(abs(i - 3), abs(j - 3)) for i in 1.0:6, j in 1.0:5]
        z[6, 5] = NaN
        # 19 cells have a result, and the safe middle is 3 by 3 with its corners cut off.
        @test shaded(z) ≈ 19 - 8.5
    end

    @testset "an infinite value of a map is shaded as past the limit" begin
        @test shaded([0.0 0.0; 1.0 1.0; Inf Inf]) > 0.8
    end

    @testset "holes! fills the cell of a map with a case with no result at a corner" begin
        z = [max(abs(i - 3), abs(j - 3)) for i in 1.0:6, j in 1.0:5]
        z[6, 5] = NaN
        ax = new_axis()
        added = added!(holes!, ax, Makie.plot!(ax, map_of(z)); marker=:xcross)
        @test length(only(filter(p -> p isa Makie.Poly, added))[1][]) == 1
    end

    @testset "the highest values of a map are inside its levels" for (z, filled) in (
        ([1.0 1.0; 2.0 2.0; 2.0 2.0], 2), (fill(3.0, 2, 2), 1))
        @test sum(area, first(draw(map_of(z)).body.plots)[1][]) ≈ filled
    end

    @testset "the legend says when a map's limit is $met" for (limit, met) in (
        (at_most(5.0), "met everywhere"), (at_most(0.5), "met nowhere"))
        drawn = draw(map_of([1.0 1.0; 2.0 2.0]; limit))
        limit!(new_axis(), drawn)
        @test occursin(met, only(legend_texts(drawn)))
    end

    @testset "the limit of a map is drawn as the contour at its value" begin
        ax = axis_of(Makie.plot(MAP))
        @test only(plots_of(Makie.Contour, ax)).levels[] == [20]
    end

    @testset "a field colors each cell by its value" begin
        @test draw(CELLS).body.color[] == [50, 70]
    end

    @testset "the limit of a field is the outline of the cells past it" begin
        ax = new_axis()
        outline = only(added!(limit!, ax, Makie.plot!(ax, CELLS)))
        @test Set(outline[1][]) == Set(Makie.Point2f.(square(1, 0)))
    end

    @testset "the boundary of one cell is its outline" begin
        @test Set(FIGURES._boundary([square(0, 0)])) == Set(square(0, 0))
    end

    @testset "two cells side by side lose the edge they share from their boundary" begin
        @test length(FIGURES._boundary([square(0, 0), square(1, 0)])) == 2 * 6
    end

    @testset "a map draws its contours at the levels it is given" begin
        fig = Makie.plot(MAP; contour=(; levels=[5.0, 10.0, 15.0]))
        @test only(plots_of(Makie.Contourf, axis_of(fig))).levels[] == [5.0, 10.0, 15.0]
    end

    @testset "a layer of lines that a map does not have is checked and draws nothing" begin
        ax = new_axis()
        @test isempty(added!(across_hole!, ax, Makie.plot!(ax, MAP)))
    end

    # The band of a sweep with uncertainties.
    """
        banded_rise(systematic=p -> 0.1) -> Collapsed

    The rise against the power at one flow, with a band: a systematic part that is the fraction
    `systematic(power)` of it, and 1 K of statistical. A `NaN` fraction leaves the band unknown
    at that power.
    """
    function banded_rise(systematic=Returns(0.1))
        rise(p, f) = (; rise=(; nominal=p / (4500 * f), sys=systematic(p) * p / (4500 * f),
                              stat=1.0))
        s = given_sweep(rise, POWERS, :flow => [0.2]; limits=LIMITS, labels=LABELS)
        banded = Studies.Sweep(nothing, s.parameters, s.levels, s.solutions, s.outputs, true,
                               s.limits, s.labels)
        return collapse(banded, :rise; versus=:power)
    end
    band_of(drawn_in) = only(plots_of(Makie.Band, drawn_in))

    @testset "a line of a sweep with uncertainties has its band around it" begin
        ax = new_axis()
        Makie.plot!(ax, banded_rise())
        nominal = [1.0e4, 2.0e4, 3.0e4, 4.0e4] ./ (4500 * 0.2)
        @test last.(band_of(ax)[1][]) ≈ 0.9 .* nominal .- 1
        @test last.(band_of(ax)[2][]) ≈ 1.1 .* nominal .+ 1
    end

    @testset "the legend names the band by its standard deviations" begin
        @test "uncertainty, 1σ" in legend_texts(draw(banded_rise()))
    end

    @testset "split draws the systematic part inside the band" begin
        ax = new_axis()
        Makie.plot!(ax, banded_rise(); band=(; split=true))
        outer, inner = plots_of(Makie.Band, ax)
        @test last.(inner[2][]) ≈ last.(outer[2][]) .- 1
    end

    @testset "a band known at one point alone is a range bar" begin
        ax = new_axis()
        Makie.plot!(ax, banded_rise(p -> p == 2.0e4 ? 0.1 : NaN))
        @test count_of(Makie.Band, ax) == 0
        @test count_of(Makie.Rangebars, ax) == 1
    end

    @testset "the legend says where a point has a value and no band" begin
        drawn = draw(banded_rise(p -> p == 4.0e4 ? NaN : 0.1))
        @test any(startswith("no band"), legend_texts(drawn))
    end

    @testset "a sweep with no uncertainties has no band" begin
        ax = new_axis()
        Makie.plot!(ax, BY_POWER)
        @test count_of(Makie.Band, ax) == 0
    end

    @testset "a limit told to label itself inline is named beside its line" begin
        ax = new_axis()
        texts = filter(p -> p isa Makie.Text,
                       added!(limit!, ax, Makie.plot!(ax, BY_POWER); inline=true))
        @test occursin("20", only(only(texts).text[]))
    end

    @testset "a layer takes only true, false or a NamedTuple of changes" begin
        @test_throws "true, false or a NamedTuple of changes" Look(; band=0.5)
    end

    @testset "an entry that is not a layer does not take true or false" begin
        @test_throws "size takes a NamedTuple of changes" Look(; size=false)
    end
end
