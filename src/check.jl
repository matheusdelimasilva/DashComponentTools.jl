# Loads a copy of the package in a fresh Julia process and compares it with the specs.

const CHECK_SCRIPT = joinpath(@__DIR__, "check_package.jl")

# Builds a copy of the package next to it, so relative paths in its manifest still work.
# `generated` is the folder to take the generated files from.
function copy_package(dir, copy, generated, files, old_files)
    mkpath(copy)
    for name in readdir(dir)
        if name in ("Project.toml", "LocalPreferences.toml", "ext", "src") || occursin(r"^Manifest.*\.toml$", name)
            cp(joinpath(dir, name), joinpath(copy, name))
        end
    end
    # Files in deps/ that you added are not replaced, so the copy needs them too.
    deps = joinpath(dir, "deps")
    if isdir(deps)
        for (root, _, names) in walkdir(deps), name in names
            file = replace(relpath(joinpath(root, name), dir), '\\' => '/')
            (file in files || file in old_files) && continue
            place(joinpath(root, name), joinpath(copy, file))
        end
    end
    for file in files
        place(joinpath(generated, file), joinpath(copy, file))
    end
end

function place(from, to)
    mkpath(dirname(to))
    cp(from, to; force = true)
end

function check_package(copy, spec::PackageSpec, tmp)
    expected = Dict(
        "package" => spec.name,
        "namespace" => spec.namespace,
        "version" => spec.upstream_version,
        "files" => [r.file for r in spec.resources],
        "components" => [Dict(
            "function" => String(c.julia_name),
            "type" => c.name,
            "props" => [p.name for p in c.props],
            "wildcards" => chop.(c.wildcard_props)) for c in spec.components])
    expected_file, result_file = joinpath(tmp, "expected.toml"), joinpath(tmp, "result.toml")
    open(io -> TOML.print(io, expected; sorted = true), expected_file, "w")
    rm(result_file; force = true)

    # Choosing dependency versions takes several seconds, so the result is kept for the next run.
    has_manifest = any(startswith("Manifest"), readdir(copy))
    project = read(joinpath(copy, "Project.toml"), String)
    known_manifest = joinpath(cache_dir("manifests"), bytes2hex(sha256("$VERSION\n$(dirname(tmp))\n$project")) * ".toml")
    if !has_manifest && isfile(known_manifest)
        cp(known_manifest, joinpath(copy, "Manifest.toml"))
    end

    # The copy's compiled files go to a depot that is deleted with it.
    depots = join([joinpath(tmp, "depot"); DEPOT_PATH], Sys.iswindows() ? ';' : ':')
    cmd = addenv(`$(Base.julia_cmd()) --startup-file=no --project=$copy $CHECK_SCRIPT $copy $expected_file $result_file`,
        "JULIA_DEPOT_PATH" => depots, "JULIA_LOAD_PATH" => nothing, "JULIA_PROJECT" => nothing)
    run_command(cmd, "The generated package does not load")
    if !has_manifest && !isfile(known_manifest)
        cp(joinpath(copy, "Manifest.toml"), known_manifest; force = true)
    end
    errors = TOML.parsefile(result_file)["errors"]
    isempty(errors) || fail("The generated package is not right:\n", join(("- " * e for e in first(errors, 20)), '\n'))
end
