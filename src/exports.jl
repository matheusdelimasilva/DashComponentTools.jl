# The names the bundle exports, read in Chromium. A changed bundle, React version or Dash version
# makes the names in the lock file outdated.

function bundle_id(resources)
    scripts = sort!([(r.file, r.sha256) for r in resources if endswith(r.file, ".js")])
    return bytes2hex(sha256(join(string(file, ' ', sha, '\n') for (file, sha) in scripts)))
end

function get_exports(bundle_dir, resources, config, previous::AbstractDict)
    id = bundle_id(resources)
    same = get(previous, "bundle", "") == id && get(previous, "react", "") == REACT_VERSION &&
        get(previous, "dash", "") == DASH_VERSION
    names = same ? String.(previous["names"]) : read_exports(bundle_dir, config)
    return Dict{String, Any}("bundle" => id, "react" => REACT_VERSION, "dash" => DASH_VERSION, "names" => names)
end

function read_exports(bundle_dir, config)
    tools = node_tools()
    scripts = filter(endswith(".js"), config.main)
    cmd = `node $(joinpath(tools, "exports.mjs")) $(abspath(bundle_dir)) $(config.namespace) $scripts`
    what = "Could not read what the bundle exports"
    output = try
        run_command(cmd, what)
    catch err
        err isa ComponentToolsError && occursin("Executable doesn't exist", err.message) || rethrow()
        @info "Installing Chromium for Playwright"
        run_command(`node $(joinpath(tools, "node_modules", "playwright", "cli.js")) install --only-shell chromium`,
            "Could not install Chromium")
        run_command(cmd, what)
    end
    return String.(JSON.parse(output))
end

function check_exports(components, names)
    missing_names = [c.name for c in components if !(c.name in names)]
    isempty(missing_names) || fail(
        "The bundle does not export ", shorten(sort!(missing_names), 10), ".\n",
        "If they are not meant for users, add them to `exclude` in $CONFIG_FILE.")
end
