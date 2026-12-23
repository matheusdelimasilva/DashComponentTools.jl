using DashComponentTools: read_lock, read_resources

@testset "config mistakes" begin
    error_for(change) = message(() -> read_config(fixture_package(config = replace(CONFIG, change))))
    @test occursin("Did you mean `prefix`?", error_for("prefix" => "prefx"))
    @test occursin("Did you mean `resources`?", error_for("[resources]" => "[resource]"))
    @test occursin("`namespace` is missing", error_for("namespace = \"dash_mantine_components\"" => ""))
    @test occursin("must be a string", error_for("prefix = \"dmc\"" => "prefix = 1"))
    @test occursin("not a JavaScript variable name", error_for("\"dash_mantine_components\"\nprefix" => "\"a-b\"\nprefix"))
    @test occursin("must start with https://", error_for("https://" => "http://"))
    @test occursin("must be one of string", error_for("\"object\"" => "\"dict\""))
    @test occursin("go together", error_for("version = " => "tag = \"1\"\nversion = "))
    @test occursin("not valid TOML", error_for("[package]" => "[package"))
    dir = fixture_package()
    write(joinpath(dir, "Project.toml"), replace(PROJECT, r"\[deps\]\n.*\n" => ""))
    @test occursin("must list DashBase", message(() -> read_config(dir)))
end

@testset "bundle files" begin
    error_for(change) = begin
        dir = fixture_package(config = replace(CONFIG, change))
        message(() -> read_resources(joinpath(dir, "bundle"), read_config(dir)))
    end
    @test occursin("does not mention: async-LineChart.js", error_for("async = [\"async-*.js\"]" => ""))
    @test occursin("Did you mean dash_mantine_components.js?", error_for("components.js" => "component.js"))
    @test occursin("`old-*.js` in [resources] matches no file", error_for("[\"async-*.js\"]" => "[\"async-*.js\", \"old-*.js\"]"))

    dir = fixture_package()
    resources = read_resources(joinpath(dir, "bundle"), read_config(dir))
    @test [(r.file, r.type, r.loading) for r in resources] ==
        [("dash_mantine_components.js", :js, :main), ("async-LineChart.js", :js, :async)]
    @test resources[2].url == "https://unpkg.com/dash_mantine_components@2.8.1/dash_mantine_components/async-LineChart.js"
end

@testset "a lock file cannot name files outside the generated ones" begin
    dir = fixture_package()
    for file in ("Project.toml", "deps/../Project.toml", "/etc/hosts", "src/helpers.jl")
        write(joinpath(dir, "DashComponents.lock"), "lock_version = 1\n[files]\n\"$file\" = \"\"\n")
        @test occursin("lists a file outside", message(() -> read_lock(dir)))
    end
end

@testset "versions agree" begin
    using_node = JSON.parsefile(joinpath(@__DIR__, "..", "node", "package.json"))["dependencies"]
    @test using_node["react"] == using_node["react-dom"] == DashComponentTools.REACT_VERSION
end
