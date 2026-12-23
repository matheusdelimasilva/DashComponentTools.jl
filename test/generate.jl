using DashBase

# One package goes through these steps in order, as each run starts Julia and some start Chromium.
dir = fixture_package()

@testset "failures leave a new package as it was" begin
    before = snapshot(dirname(dir))
    config = joinpath(dir, "DashComponents.toml")

    write(config, replace(CONFIG, "exclude = [\"ChipGroupContext\"]" => ""))
    @test occursin("does not export ChipGroupContext", message(() -> generate(dir)))
    @test sort(readdir(dir)) == ["DashComponents.toml", "Project.toml", "bundle", "metadata.json"]
    write(config, CONFIG)

    mkpath(joinpath(dir, "src"))
    write(joinpath(dir, "src", "DashMantineFixture.jl"), "module DashMantineFixture\nend\n")
    @test occursin("does not include generated.jl", message(() -> generate(dir)))
    write(joinpath(dir, "src", "DashMantineFixture.jl"),
        "module DashMantineFixture\ninclude(\"generated.jl\")\nend\n")
    @test occursin("__init__() = register_resources()", message(() -> generate(dir)))
    rm(joinpath(dir, "src"); recursive = true)

    @test keys(snapshot(dirname(dir))) == keys(before)
end

@testset "first run" begin
    project = read(joinpath(dir, "Project.toml"))
    report = generate(dir)
    @test report.components == 8
    @test report.written == ["deps/async-LineChart.js", "deps/dash-metadata.json",
        "deps/dash_mantine_components.js", "src/generated.jl", "src/DashMantineFixture.jl",
        "src/helpers.jl", "DashComponents.lock"]
    @test only(report.warnings) == "Left out 1 props that take a function: MantineProvider.getRootElement."
    @test read(joinpath(dir, "Project.toml")) == project
    @test readdir(dirname(dir)) == [basename(dir)]   # no temporary folder left
    @test !ispath(joinpath(dir, "Manifest.toml"))

    text = read(joinpath(dir, "src", "generated.jl"), String) * read(joinpath(dir, "DashComponents.lock"), String)
    @test !occursin(dir, text) && !occursin(homedir(), text) && !occursin('\r', text)

    metadata = JSON.parsefile(joinpath(dir, "deps", "dash-metadata.json"))
    @test metadata["schema_version"] == 1
    @test metadata["namespace"] == "dash_mantine_components"
    @test metadata["children_props"]["Slider"] == ["label", "marks[]{}", "thumbChildren"]
    @test !haskey(metadata["children_props"], "Title")
end

@testset "a second run changes nothing" begin
    before = snapshot(dir)
    report = generate(dir)
    @test isempty(report.written) && isempty(report.removed)
    @test occursin("nothing changed", sprint(show, MIME"text/plain"(), report))
    validate(dir)
    @test snapshot(dir) == before
end

# The generated code, loaded here to try the constructors.
module Generated end
Base.include(Generated, joinpath(dir, "src", "generated.jl"))

@testset "constructors" begin
    G = Generated
    button = G.dmc_button("Save"; id = "save", var"data-kind" = "main", var"aria-label" = "Save")
    @test button isa DashBase.Component
    @test button.children == "Save"
    @test DashBase.get_type(button) == "Button"
    @test DashBase.get_namespace(button) == "dash_mantine_components"
    @test G.dmc_button(id = "save") do
        ["a", "b"]
    end.children == ["a", "b"]
    @test G.dmc_title("Hi"; order = 1, style = (color = "red",)).order == 1
    @test G.dmc_menutarget("Open").children == "Open"
    @test :dmc_button in names(G)
    @test_throws MethodError G.dmc_slider("no children")

    @test_throws ErrorException G.dmc_slider(vlaue = 3)
    @test message(() -> G.dmc_slider(vlaue = 3)) == "dmc_slider has no property `vlaue`. Did you mean `value`?"
    @test message(() -> G.dmc_button(onclick = 3)) == "dmc_button has no property `onclick`. Did you mean `n_clicks`?"
    @test message(() -> G.dmc_menutarget(id = "x")) == "dmc_menutarget has no property `id`."

    text = string(Core.eval(G, :(Base.Docs.@doc dmc_title)))
    @test occursin("order", text) && occursin("aria-*", text)
end

@testset "files edited by hand" begin
    file = joinpath(dir, "src", "generated.jl")
    original = read(file, String)
    write(file, original * "# mine\n")
    before = snapshot(dir)
    @test occursin("not as DashComponentTools wrote them: src/generated.jl", message(() -> generate(dir)))
    @test occursin("src/generated.jl was edited by hand", message(() -> validate(dir)))
    @test snapshot(dir) == before
    @test generate(dir; force = true).written == ["src/generated.jl"]
    @test read(file, String) == original

    # An unlisted file in the way is not replaced either. A missing file is written again.
    write(joinpath(dir, "deps", "extra.js"), "mine")
    write(joinpath(dir, "bundle", "extra.js"), "theirs")
    write(joinpath(dir, "DashComponents.toml"), replace(CONFIG, "\"async-*.js\"" => "\"async-*.js\", \"extra.js\""))
    @test occursin("deps/extra.js", message(() -> generate(dir)))
    @test read(joinpath(dir, "deps", "extra.js"), String) == "mine"
    rm(joinpath(dir, "deps", "extra.js"))
    rm(joinpath(dir, "bundle", "extra.js"))
    write(joinpath(dir, "DashComponents.toml"), CONFIG)
    rm(joinpath(dir, "deps", "async-LineChart.js"))
    @test occursin("deps/async-LineChart.js is missing", message(() -> validate(dir)))
    @test generate(dir).written == ["deps/async-LineChart.js"]
end

@testset "a changed library" begin
    helpers = joinpath(dir, "src", "helpers.jl")
    write(helpers, "helper() = dmc_button(\"help\")\nexport helper\n")
    mv(joinpath(dir, "bundle", "async-LineChart.js"), joinpath(dir, "bundle", "async-Charts.js"))
    write(joinpath(dir, "bundle", "async-Charts.js"), "// new")

    if Sys.isunix() && ccall(:getuid, Cint, ()) != 0
        # The files in deps/ are replaced first. src/ is read-only, so generated.jl then fails.
        write(joinpath(dir, "DashComponents.toml"), replace(CONFIG, "2.8.1" => "2.8.2"))
        before = snapshot(dir)
        chmod(joinpath(dir, "src"), 0o555)
        try
            @test occursin("permission denied", message(() -> generate(dir)))
        finally
            chmod(joinpath(dir, "src"), 0o755)
        end
        after = snapshot(dir)
        @test Dict(k => v[2] for (k, v) in after) == Dict(k => v[2] for (k, v) in before)
        @test readdir(dirname(dir)) == [basename(dir)]
        write(joinpath(dir, "DashComponents.toml"), CONFIG)
    end

    @test occursin("deps/async-LineChart.js is no longer generated", message(() -> validate(dir)))
    report = generate(dir)
    @test report.written == ["deps/async-Charts.js", "src/generated.jl", "DashComponents.lock"]
    @test report.removed == ["deps/async-LineChart.js"]
    @test startswith(read(helpers, String), "helper()")
end

@testset "a run that was cut off can be repeated" begin
    # The new files are in place, the lock file is still the old one.
    old_lock = read(joinpath(dir, "DashComponents.lock"))
    write(joinpath(dir, "DashComponents.toml"), replace(CONFIG, "2.8.1" => "2.8.2"))
    generate(dir)
    new_lock = read(joinpath(dir, "DashComponents.lock"))
    write(joinpath(dir, "DashComponents.lock"), old_lock)
    @test generate(dir).written == ["DashComponents.lock"]
    @test read(joinpath(dir, "DashComponents.lock")) == new_lock
end
