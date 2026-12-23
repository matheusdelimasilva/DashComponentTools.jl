# Generates the packages in examples/ from PyPI and GitHub.

function generate_example(name)
    dir = joinpath(realpath(mktempdir()), name)
    mkpath(dir)
    for file in ("Project.toml", "DashComponents.toml")
        cp(joinpath(@__DIR__, "..", "examples", name, file), joinpath(dir, file))
    end
    report = generate(dir)
    before = snapshot(dir)
    @test isempty(generate(dir).written)
    @test snapshot(dir) == before
    return dir, report
end

children_props(dir) = JSON.parsefile(joinpath(dir, "deps", "dash-metadata.json"))["children_props"]

@testset "AG Grid 31.3.1" begin
    dir, report = generate_example("DashAgGrid.jl")
    @test report.components == 1
    @test isempty(report.warnings)
    @test isempty(children_props(dir))
end

@testset "Mantine 2.8.1" begin
    dir, report = generate_example("DashMantineComponents.jl")
    @test report.components == 183
    @test report.warnings == ["Left out 1 props that take a function: MantineProvider.getRootElement."]
    props = children_props(dir)
    @test length(props) == 69
    @test props["Slider"] == ["label", "marks[]{}", "thumbChildren"]
    @test props["RingProgress"] == ["label", "sections[]{}"]
    @test "data.body[]" in props["Table"]
end
