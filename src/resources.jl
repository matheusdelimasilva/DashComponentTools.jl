function read_resources(bundle_dir::AbstractString, config::Config)
    files = String[]
    for (root, _, names) in walkdir(bundle_dir), name in names
        push!(files, replace(relpath(joinpath(root, name), bundle_dir), '\\' => '/'))
    end
    sort!(files)

    for file in config.main
        file in files && continue
        fail("$CONFIG_FILE: the bundle has no file $file.",
            did_you_mean(file, filter(f -> endswith(f, r"\.js|\.css"), files)))
    end
    resources = [resource(bundle_dir, file, :main, config) for file in config.main]
    uncovered = String[]
    for file in files
        if file in config.main || matches_any(file, config.ignore)
            continue
        elseif matches_any(file, config.async)
            push!(resources, resource(bundle_dir, file, :async, config))
        elseif matches_any(file, config.dynamic)
            push!(resources, resource(bundle_dir, file, :dynamic, config))
        elseif endswith(file, r"\.js|\.css")
            push!(uncovered, file)
        end
    end
    isempty(uncovered) || fail(
        "The bundle has files that $CONFIG_FILE does not mention: ", shorten(uncovered, 10), ".\n",
        "Add each to `main`, `async`, `dynamic` or `ignore` in [resources].")
    for pattern in Iterators.flatten((config.async, config.dynamic, config.ignore))
        any(f -> occursin(glob_regex(pattern), f), files) ||
            fail("$CONFIG_FILE: `$pattern` in [resources] matches no file of the bundle.")
    end
    return resources
end

resource(dir, file, loading, config) = ResourceSpec(
    file, endswith(file, r"\.css(\.map)?") ? :css : :js, loading,
    config.cdn === nothing ? nothing : config.cdn * file, sha256_file(joinpath(dir, file)))
