# Gets the bundle and the component metadata named in [source].

"The inputs of one run. `lock` is what the lock file records about them."
struct Inputs
    bundle_dir::String
    metadata::String
    upstream_version::String
    lock::Dict{String, Any}
end

cache_dir(name) = @get_scratch!(name)

sha256_file(path) = open(io -> bytes2hex(sha256(io)), path)

# `previous` is the [inputs] section of the lock file. It lets a repeated run work from the cache.
function get_inputs(config::Config, previous::AbstractDict, tmp::AbstractString)
    bundle_dir, bundle_version, bundle_lock = get_bundle(config, get(previous, "bundle", Dict()), tmp)
    lock = Dict{String, Any}("bundle" => bundle_lock)
    version = something(config.version, bundle_version, config.tag, Some(nothing))
    version === nothing && fail("$CONFIG_FILE: add the library's `version` to [source].")

    if config.repo === nothing
        path = if config.metadata === nothing
            joinpath(bundle_dir, "metadata.json")
        else
            joinpath(config.dir, chopprefix(config.metadata, "path:"))
        end
        isfile(path) || fail(config.metadata === nothing ?
            "The bundle has no metadata.json. Set `repo`, `tag` and `components` in [source] to read it from the source code." :
            "$CONFIG_FILE: metadata file $(config.metadata) does not exist.")
        metadata = read(path, String)
    else
        metadata, lock["source"] = get_source_metadata(config, previous)
    end
    lock["metadata"] = Dict("sha256" => bytes2hex(sha256(metadata)))
    return Inputs(bundle_dir, metadata, version, lock)
end

function get_bundle(config, previous, tmp)
    spec = config.bundle
    if startswith(spec, "path:")
        dir = joinpath(config.dir, chopprefix(spec, "path:"))
        isdir(dir) || fail("$CONFIG_FILE: bundle folder $dir does not exist.")
        return dir, nothing, Dict{String, Any}("from" => spec)
    end
    m = match(r"^pypi:([A-Za-z0-9][A-Za-z0-9._-]*)==([A-Za-z0-9.!+_-]+)$", spec)
    m === nothing && fail("$CONFIG_FILE: `bundle` must be \"pypi:name==version\" or \"path:folder\", not \"$spec\".")
    name, version = String.(m.captures)
    url, sha = if get(previous, "from", "") == spec
        previous["url"], previous["sha256"]
    else
        find_wheel(name, version)
    end
    wheel = download_file(url, sha)
    unpacked = joinpath(tmp, "wheel")
    unzip(wheel, unpacked)
    dir = joinpath(unpacked, config.namespace)
    isdir(dir) || fail("The $name $version wheel has no $(config.namespace) folder. ",
        "It has: ", shorten(sort!(readdir(unpacked))), ".")
    return dir, version, Dict{String, Any}("from" => spec, "url" => url, "sha256" => sha)
end

function find_wheel(name, version)
    release = try
        JSON.parse(take!(Downloads.download("https://pypi.org/pypi/$name/$version/json", IOBuffer())))
    catch err
        err isa Downloads.RequestError || rethrow()
        err.response.status == 404 && fail("PyPI has no $name $version.")
        fail("Could not reach PyPI: ", err.message)
    end
    wheels = sort!([f for f in release["urls"] if f["packagetype"] == "bdist_wheel"]; by = f -> f["filename"])
    isempty(wheels) && fail("$name $version has no wheel on PyPI.")
    i = something(findfirst(f -> endswith(f["filename"], "-none-any.whl"), wheels), 1)
    return String(wheels[i]["url"]), String(wheels[i]["digests"]["sha256"])
end

# Downloads are stored by checksum, and checked each time they are used.
function download_file(url, sha)
    occursin(r"^[0-9a-f]{64}$", sha) || fail("Invalid checksum for $url: $sha")
    startswith(url, "https://") || fail("Not an https address: $url")
    path = joinpath(cache_dir("downloads"), sha)
    isfile(path) && sha256_file(path) == sha && return path
    @info "Downloading $(basename(url))"
    part = tempname(dirname(path))
    try
        Downloads.download(url, part)
        found = sha256_file(part)
        found == sha || fail("$url has checksum $found instead of $sha.")
        mv(part, path; force = true)
    catch err
        err isa Downloads.RequestError && fail("Could not download $url: ", err.message)
        rethrow()
    finally
        rm(part; force = true)
    end
    return path
end

function unzip(archive, dir)
    mkpath(dir)
    run_command(`$(p7zip_jll.p7zip()) x -y -tzip -o$dir $archive`, "Could not unpack $archive")
    for (root, dirs, files) in walkdir(dir), name in Iterators.flatten((dirs, files))
        islink(joinpath(root, name)) && fail("$archive contains a symbolic link, $name.")
    end
end

# Runs a command and returns its output. On failure the message has the end of its error output.
function run_command(cmd::Cmd, what)
    out, err = IOBuffer(), IOBuffer()
    process = try
        run(pipeline(ignorestatus(cmd); stdin = devnull, stdout = out, stderr = err))
    catch e
        e isa Base.IOError || rethrow()
        fail("$what: `$(first(cmd.exec))` could not be started. Is it installed?")
    end
    output = String(take!(out))
    if !success(process)
        text = strip(String(take!(err)))
        isempty(text) && (text = strip(output))
        lines = split(text, '\n')
        fail("$what:\n", join(last(lines, 25), '\n'))
    end
    return output
end

# --- metadata from source code ---------------------------------------------------------------

# Prop names Dash reserves.
const RESERVED_PROPS =
    raw"^UNDEFINED$|^REQUIRED$|^to_plotly_json$|^available_properties$|^available_wildcard_properties$|^_.*$"

# Extraction needs the library's npm packages, so the result is cached by commit.
function get_source_metadata(config, previous)
    source = get(previous, "source", Dict())
    same = all(get(source, k, nothing) == v for (k, v) in
        ("repo" => config.repo, "tag" => config.tag, "components" => config.components_path))
    commit = same ? source["commit"] : nothing
    if commit !== nothing
        path = metadata_cache_path(config, commit)
        expected = get(get(previous, "metadata", Dict()), "sha256", "")
        isfile(path) && sha256_file(path) == expected && return read(path, String), source_lock(config, commit)
    end

    checkout = mktempdir(cache_dir("sources"))
    try
        @info "Reading the components of $(config.repo) at $(config.tag). This installs its npm packages."
        run_command(`git -c advice.detachedHead=false clone --quiet --depth=1 --branch=$(config.tag) -- $(config.repo) $checkout`,
            "Could not clone $(config.repo) at $(config.tag)")
        found = strip(run_command(`git -C $checkout rev-parse HEAD`, "Could not read the commit"))
        commit === nothing || commit == found ||
            fail("$(config.tag) of $(config.repo) moved from commit $commit to $found. ",
                "If that is expected, delete $LOCK_FILE and generate again.")
        isfile(joinpath(checkout, "package-lock.json")) ||
            fail("$(config.repo) has no package-lock.json, so its npm packages cannot be installed repeatably.")
        npm_install(checkout)
        metadata = extract_metadata(checkout, config.components_path)
        path = metadata_cache_path(config, found)
        part = tempname(dirname(path))
        write(part, metadata)
        mv(part, path; force = true)
        return metadata, source_lock(config, String(found))
    finally
        rm(checkout; recursive = true, force = true)
    end
end

source_lock(config, commit) = Dict{String, Any}(
    "repo" => config.repo, "tag" => config.tag, "components" => config.components_path, "commit" => commit)

function metadata_cache_path(config, commit)
    key = join((commit, config.components_path, node_tools_id()), '\n')
    return joinpath(cache_dir("metadata"), bytes2hex(sha256(key)) * ".json")
end

function extract_metadata(checkout, components_path)
    isdir(joinpath(checkout, components_path)) || fail("$CONFIG_FILE: the source has no folder $components_path.")
    script = joinpath(node_tools(), "extract-meta.js")
    cmd = `node $script '\.test\.' $RESERVED_PROPS $components_path`
    cmd = addenv(Cmd(cmd; dir = checkout), "MODULES_PATH" => joinpath(checkout, "node_modules"))
    metadata = run_command(cmd, "Could not read the component metadata")
    isempty(metadata) && fail("Reading the component metadata from $components_path gave no result.")
    return metadata
end

# --- Node tools --------------------------------------------------------------------------------

const NODE_DIR = joinpath(dirname(@__DIR__), "node")
const NODE_FILES = ["exports.mjs", "extract-meta.js", "package-lock.json", "package.json"]

node_tools_id() = bytes2hex(sha256(join(sha256_file(joinpath(NODE_DIR, f)) for f in NODE_FILES)))

# The Node scripts with their packages installed. The installed Julia package is read-only, so they
# are copied to the cache.
function node_tools()
    dir = joinpath(cache_dir("node"), node_tools_id())
    isdir(dir) && return dir
    @info "Installing the Node tools"
    part = mktempdir(dirname(dir))
    try
        for f in NODE_FILES
            write(joinpath(part, f), read(joinpath(NODE_DIR, f)))
        end
        npm_install(part)
        isdir(dir) || mv(part, dir)
    finally
        rm(part; recursive = true, force = true)
    end
    return dir
end

# Packages' install scripts do not run.
npm_install(dir) =
    run_command(Cmd(`npm ci --ignore-scripts --no-audit --no-fund`; dir), "Could not install npm packages")
