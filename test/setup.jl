using DashComponentTools, JSON, Test
using DashComponentTools: ComponentToolsError, TypeSpec, read_components, read_config

const FIXTURE = joinpath(@__DIR__, "fixtures", "mantine")

const CONFIG = """
[package]
namespace = "dash_mantine_components"
prefix = "dmc"

[source]
bundle = "path:bundle"
metadata = "metadata.json"
version = "2.8.1"

[resources]
main = "dash_mantine_components.js"
cdn = "https://unpkg.com/dash_mantine_components@2.8.1/dash_mantine_components/"
async = ["async-*.js"]

[components]
exclude_paths = ["**/fragments/**"]
exclude = ["ChipGroupContext"]

[types]
MantineStyleProp = "object"
"""

const PROJECT = """
name = "DashMantineFixture"
uuid = "5d2f1a35-1f0c-4c2e-9a62-0f6d3f0c7a11"
version = "0.1.0"

[deps]
DashBase = "03207cf0-e2b3-4b91-9ca8-690cf0fb507e"
"""

# A new package folder made from the Mantine fixture. Its parent folder is empty otherwise.
function fixture_package(; config = CONFIG)
    dir = joinpath(realpath(mktempdir()), "DashMantineFixture.jl")
    mkpath(dir)
    cp(joinpath(FIXTURE, "bundle"), joinpath(dir, "bundle"))
    cp(joinpath(FIXTURE, "metadata.json"), joinpath(dir, "metadata.json"))
    write(joinpath(dir, "Project.toml"), PROJECT)
    write(joinpath(dir, "DashComponents.toml"), config)
    return dir
end

# Path => (modification time, content) of every file below `dir`.
snapshot(dir) = Dict(relpath(joinpath(root, f), dir) => (mtime(joinpath(root, f)), read(joinpath(root, f)))
    for (root, _, files) in walkdir(dir) for f in files)

function message(f)
    try
        f()
    catch err
        return sprint(showerror, err)
    end
    return "no error"
end
