"""
Turns React components for Dash into Julia packages. See [`generate`](@ref) and [`validate`](@ref).
"""
module DashComponentTools

import Downloads, JSON, TOML
using SHA: sha256
using Scratch: @get_scratch!
import p7zip_jll

export generate, validate

# What the generated packages are made for. node/package.json has the same React version, and
# node/extract-meta.js comes from this Dash commit.
const DASH_VERSION = "4.5.2"
const DASH_COMMIT = "3444d10b03b62ace278622b6c5a2a825d679105e"
const REACT_VERSION = "18.3.1"
const METADATA_SCHEMA = 1

include("closest.jl")
include("specs.jl")
include("config.jl")
include("metadata.jl")
include("render.jl")
include("lock.jl")
include("sources.jl")
include("resources.jl")
include("exports.jl")
include("write.jl")
include("check.jl")

"What a run did. `warnings` lists what to look at."
struct Report
    package::String
    components::Int
    written::Vector{String}
    removed::Vector{String}
    warnings::Vector{String}
end

function Base.show(io::IO, ::MIME"text/plain", r::Report)
    changes = isempty(r.written) && isempty(r.removed) ? "nothing changed" :
        "$(length(r.written)) files written, $(length(r.removed)) removed"
    print(io, r.package, ": ", r.components, " components, ", changes)
    for w in r.warnings
        print(io, "\nWarning: ", replace(w, "\n" => "\n  "))
    end
end

"""
    generate(dir = "."; force = false)

Generate the Julia package in `dir` from the components named in its `DashComponents.toml`.

It writes `src/generated.jl`, the files in `deps/` and `DashComponents.lock`, and creates
`src/<Package>.jl` and `src/helpers.jl` if they are missing. It never changes `Project.toml` or files
you wrote. The result is loaded in a fresh Julia process first, and if anything fails the package
stays as it was.

If a generated file was edited by hand, nothing is written. `force = true` overwrites it.
"""
generate(dir::AbstractString = "."; force::Bool = false) = in_workspace(dir) do dir, tmp
    config = read_config(dir)
    lock = read_lock(dir)
    starters = starter_files(config)
    package = resolve(config, lock, tmp)

    old = get(lock, "files", Dict{String, Any}())
    new = package.files
    if !force
        changed = changed_by_hand(dir, old, new)
        isempty(changed) || fail(
            "These generated files are not as DashComponentTools wrote them: ", shorten(changed, 10), ".\n",
            "Move your changes to src/helpers.jl, or use `generate(dir; force = true)` to overwrite them.")
    end
    stage = package.stage
    for (file, text) in starters
        write(joinpath(mkpath(joinpath(stage, "src")), basename(file)), text)
    end
    write(joinpath(stage, LOCK_FILE), render_lock(package.inputs, package.exports, new))

    # Files that would not change stay untouched. The lock file is last.
    current(file) = isfile(joinpath(dir, file)) &&
        sha256_file(joinpath(dir, file)) == sha256_file(joinpath(stage, file))
    order = [sort!(collect(keys(new))); sort!(collect(keys(starters))); LOCK_FILE]
    written = filter(!current, order)
    removed = sort!([f for f in keys(old) if !haskey(new, f) && isfile(joinpath(dir, f))])
    if !isempty(written) || !isempty(removed)
        copy = joinpath(tmp, "package")
        copy_package(dir, copy, stage, [collect(keys(new)); collect(keys(starters))], keys(old))
        check_package(copy, package.spec, tmp)
        replace_files(dir, stage, joinpath(tmp, "backup"), written, removed)
    end
    return Report(config.package_name, length(package.spec.components), written, removed, package.warnings)
end

"""
    validate(dir = ".")

Check the package in `dir` without changing it: its generated files are what `generate` would write,
the bundle exports every component, and the package loads. Throws an error that lists what is wrong.
"""
validate(dir::AbstractString = ".") = in_workspace(dir) do dir, tmp
    config = read_config(dir)
    lock = read_lock(dir)
    isempty(lock) && fail("$dir has no $LOCK_FILE. Run `generate` first.")
    package = resolve(config, lock, tmp)

    problems = String[]
    old = lock["files"]
    new = package.files
    for file in sort!(collect(union(keys(old), keys(new))))
        path = joinpath(dir, file)
        if !haskey(new, file)
            isfile(path) && push!(problems, "$file is no longer generated")
        elseif !isfile(path)
            push!(problems, "$file is missing")
        elseif sha256_file(path) != new[file]
            push!(problems, sha256_file(path) == get(old, file, "") ?
                "$file is out of date" : "$file was edited by hand")
        end
    end
    render_lock(package.inputs, package.exports, new) == read(joinpath(dir, LOCK_FILE), String) ||
        isempty(problems) && push!(problems, "$LOCK_FILE is out of date")
    isempty(problems) ||
        fail("$(config.package_name) differs from what `generate` would write:\n", join("- " .* problems, '\n'))

    copy = joinpath(tmp, "package")
    copy_package(dir, copy, dir, collect(keys(new)), keys(old))
    check_package(copy, package.spec, tmp)
    return Report(config.package_name, length(package.spec.components), String[], String[], package.warnings)
end

# Runs `f(dir, tmp)` with a temporary folder next to the package, so files can be moved into it.
function in_workspace(f, dir)
    dir = abspath(expanduser(dir))
    isdir(dir) || fail("No folder $dir.")
    dir = realpath(dir)
    tmp = mktempdir(dirname(dir); prefix = ".dash-component-tools-", cleanup = false)
    keep = false
    try
        return f(dir, tmp)
    catch err
        keep = err isa RollbackError   # it holds the only copy of the old files
        rethrow()
    finally
        keep || rm(tmp; recursive = true, force = true)
    end
end

# Reads the inputs, checks them, and writes the generated files to a stage folder.
function resolve(config::Config, lock::AbstractDict, tmp)
    inputs = get_inputs(config, get(lock, "inputs", Dict()), tmp)
    notes = ReaderNotes()
    components = read_components(inputs.metadata, config, notes)
    resources = read_resources(inputs.bundle_dir, config)
    exports = get_exports(inputs.bundle_dir, resources, config, get(lock, "exports", Dict()))
    check_exports(components, exports["names"])
    spec = PackageSpec(config.package_name, config.namespace, inputs.upstream_version, components, resources)

    stage = joinpath(tmp, "stage")
    mkpath(joinpath(stage, "src"))
    mkpath(joinpath(stage, "deps"))
    write(joinpath(stage, GENERATED_FILE), render_module(spec))
    write(joinpath(stage, METADATA_FILE), render_metadata(spec))
    for r in resources
        "deps/$(r.file)" == METADATA_FILE && fail("The bundle has its own dash-metadata.json.")
        place(joinpath(inputs.bundle_dir, r.file), joinpath(stage, "deps", r.file))
    end
    files = Dict(file => sha256_file(joinpath(stage, file))
        for file in [GENERATED_FILE; METADATA_FILE; ["deps/$(r.file)" for r in resources]])
    return (; spec, stage, files, inputs = inputs.lock, exports, warnings = warnings(notes))
end

function warnings(notes::ReaderNotes)
    list = copy(notes.messages)
    for (raw, props) in sort!(collect(notes.uncertain); by = first)
        push!(list, "Only functions were found in the type `$raw`, which $(length(props)) props have: " *
            shorten(props) * ".\nThey accept any value. If the type is known, add it to [types] in $CONFIG_FILE.")
    end
    isempty(notes.dropped) || push!(list,
        "Left out $(length(notes.dropped)) props that take a function: " * shorten(notes.dropped) * ".")
    return list
end

function starter_files(config)
    files = Dict(
        "src/$(config.package_name).jl" => """
            module $(config.package_name)

            include("generated.jl")
            include("helpers.jl")

            __init__() = register_resources()

            end
            """,
        "src/helpers.jl" => "# Your own functions. DashComponentTools does not change this file.\n")
    return filter(((file, _),) -> !ispath(joinpath(config.dir, file)), files)
end

end
