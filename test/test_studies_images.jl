# How the figures of `Studies` look. A few are drawn again and compared with the images in
# `reference_figures/`, and a figure that looks different fails. What a figure must show,
# whatever it looks like, is checked in `test_studies_figures.jl`.
#
# When a figure fails, the test prints where it saved the new image and one that is black
# around what differs. If the new look is the one you want, save the references again, open
# those that changed, and commit them:
#
#     STREAM_UPDATE_FIGURES=1 julia --project=docs test/test_studies_images.jl
using Test
using STREAM
using STREAM.Studies

@isdefined(build_loop) || include("fixtures.jl")

if Base.find_package("CairoMakie") === nothing
    @warn "CairoMakie is not installed in this environment, so the images are not compared"
else
    using CairoMakie: CairoMakie, Makie

    const REFERENCES = joinpath(@__DIR__, "reference_figures")
    const UPDATE_FIGURES = get(ENV, "STREAM_UPDATE_FIGURES", "") == "1"

    # Two images look alike when their mean colors over every square of `SIDE` by `SIDE`
    # pixels are within `TOLERANCE` of each other, on a scale from 0 to 1. Smoothing all the
    # edges in another way moves a mean by up to 0.03, and a limit line that turns from orange
    # to red by 0.06.
    const SIDE, TOLERANCE = 8, 0.04

    """
        reference_figures() -> Vector{Pair{String,Makie.Figure}}

    The figures that have a reference image, by name. They are drawn from made-up outputs
    over the power and the flow of a plate.
    """
    function reference_figures()
        shape(z) = sinpi(z) + 0.4z
        plate(power, flow) =
            (; rise=power / (4200 * flow),
             wall=[40 + power / flow^0.8 / 2000 * shape((k - 0.5) / 12) for k in 1:12])
        sweep_without(holes...) = given_sweep(
            (power, flow) -> (power, flow) in holes ? "no result" : plate(power, flow),
            :power => (10:10:50) .* 1e3, :flow => [0.2, 0.3, 0.4];
            limits=[:rise => at_most(30.0), :wall => at_most(80.0), :T => at_most(90.0)],
            labels=[:power => Label("Power", "kW", 1e-3), :flow => Label("Flow", "kg/s"),
                    :rise => Label("Coolant temperature rise", "K"),
                    :wall => Label("Wall temperature", "°C"),
                    :T => Label("Temperature", "°C")])
        whole, cornerless = sweep_without(), sweep_without((5.0e4, 0.2))
        # A line has a case with no result between two solved ones at 0.3 kg/s.
        gappy = sweep_without((5.0e4, 0.2), (3.0e4, 0.3))
        against_power(study) = collapse(study, :rise; versus=:power)

        x, z = range(0.0, 1.3e-3, 5), range(0.0, 0.6, 13)
        grid = [(i, j) for j in 1:12 for i in 1:4]
        hot(i, j) = 40 + 50 * shape((j - 0.5) / 12) - 4 * (i - 2.5)^2
        corners(i, j) =
            [(x[i], z[j]), (x[i + 1], z[j]), (x[i + 1], z[j + 1]), (x[i], z[j + 1])]
        solid = Field(whole,
                      NamedTuple[(; quantity=:T, cell, value=hot(ij...))
                                 for (cell, ij) in enumerate(grid)],
                      Any[:T], Pair[], NamedTuple[], [corners(ij...) for ij in grid],
                      (Label("Across the plate", "mm", 1e3), Label("Along the plate", "m")))

        return [
            "default lines" => Makie.plot(against_power(gappy)),
            "profile" => Makie.plot(profile(whole, :wall; at=:flow => 0.3)),
            "required" => Makie.plot(required(gappy, :rise, :wall; solve_for=:power,
                                              versus=:flow); shade=true),
            "map" => Makie.plot(collapse(cornerless, :rise; versus=(:power, :flow))),
            "field" => Makie.plot(solid),
            "multi-panel" => Makie.plot(against_power(whole); col=:flow,
                                        axis=(; width=180, height=150)),
            "bottom legend" => Makie.plot(against_power(whole);
                                          legend=(; position=:bottom)),
            # 85 mm wide, in 8 pt text.
            "small" => Makie.plot(profile(whole, :wall; at=:flow => 0.3);
                                  scale=8 / 13, figure=(; size=(241, 250)),
                                  legend=(; position=:bottom)),
        ]
    end

    """
        square_difference(new, old) -> Matrix{Float64}

    The difference between the mean colors of two images over the square of `SIDE` by `SIDE`
    pixels that starts at each pixel: the largest of those in red, green and blue. The mean
    evens out how the edges of lines and letters are smoothed, which can differ between
    machines. Where one image is larger, the other is white.
    """
    function square_difference(new, old)
        rows, cols = max.(size(new), size(old))
        channels(c) = Makie.Vec3d(c.r, c.g, c.b)
        color(image, I) = channels(Makie.RGBf(get(image, Tuple(I), Makie.RGBf(1, 1, 1))))
        apart = [color(new, I) - color(old, I) for I in CartesianIndices((rows, cols))]
        return [maximum(abs, sum(view(apart, i:(i + SIDE - 1), j:(j + SIDE - 1)))) / SIDE^2
                for i in 1:(rows - SIDE + 1), j in 1:(cols - SIDE + 1)]
    end

    # PNGFiles compresses by run lengths unless told otherwise, and the hatching of a shaded
    # figure then takes four times the space.
    save_image(path, image) =
        Makie.FileIO.save(path, Makie.RGB.(image); compression_level=9, compression_strategy=0)

    # One testset around the rest, so every figure is compared before one fails the run.
    @testset "the figures of a study look as their references" begin
        @testset "the $name figure looks as its reference" for (name, fig) in
                                                               reference_figures()
            file = replace(name, " " => "_")
            reference = joinpath(REFERENCES, "$file.png")
            new = Makie.colorbuffer(fig; px_per_unit=1)
            UPDATE_FIGURES && save_image(reference, new)
            apart = square_difference(new, Makie.FileIO.load(reference))
            if maximum(apart) > TOLERANCE
                dir = mktempdir(; cleanup=false)
                paths = joinpath.(dir, ["$(file)_new.png", "$(file)_difference.png"])
                save_image(paths[1], new)
                save_image(paths[2], Makie.Gray.(apart .<= TOLERANCE))
                new_image, difference = paths
                @warn "the $name figure looks different" reference new_image difference
            end
            @test maximum(apart) <= TOLERANCE
        end
    end
end
