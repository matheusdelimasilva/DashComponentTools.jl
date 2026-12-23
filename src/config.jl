const CONFIG_FILE = "DashComponents.toml"

struct Config
    dir::String
    package_name::String
    namespace::String
    prefix::String
    # [source]
    bundle::String
    metadata::Union{Nothing, String}
    version::Union{Nothing, String}
    repo::Union{Nothing, String}
    tag::Union{Nothing, String}
    components_path::Union{Nothing, String}
    # [resources]
    main::Vector{String}
    cdn::Union{Nothing, String}
    async::Vector{String}
    dynamic::Vector{String}
    ignore::Vector{String}
    # [components]
    exclude_paths::Vector{String}
    exclude::Vector{String}
    rename::Dict{String, String}
    # [types]
    types::Dict{String, TypeSpec}
end

const CONFIG_KEYS = Dict(
    "package" => ["namespace", "prefix"],
    "source" => ["bundle", "metadata", "version", "repo", "tag", "components"],
    "resources" => ["main", "cdn", "async", "dynamic", "ignore"],
    "components" => ["exclude_paths", "exclude", "rename"],
)

const CONFIG_TYPES = ["string", "number", "bool", "array", "object", "node", "any"]

function read_config(dir::AbstractString)
    path = joinpath(dir, CONFIG_FILE)
    isfile(path) || fail("No $CONFIG_FILE in $dir.")
    data = parse_toml(path)
    check_keys(data, [collect(keys(CONFIG_KEYS)); "types"], "section")
    for (section, allowed) in CONFIG_KEYS
        table = get(data, section, Dict{String, Any}())
        table isa AbstractDict || fail("$CONFIG_FILE: `$section` must be a section, `[$section]`.")
        check_keys(table, allowed, "key in [$section]")
    end

    function value(section, key, T, default)
        table = get(data, section, Dict{String, Any}())
        haskey(table, key) || return default === :required ?
            fail("$CONFIG_FILE: `$key` is missing from [$section].") : default
        v = table[key]
        T === Vector{String} && v isa String && return [v]
        T === Vector{String} && v isa Vector && all(x -> x isa String, v) && return String[v...]
        T === String && v isa String && return v
        T === Dict && v isa AbstractDict && all(x -> x isa String, values(v)) &&
            return Dict{String, String}(v)
        expected = T === String ? "a string" : T === Dict ? "a table of strings" : "a string or a list of strings"
        fail("$CONFIG_FILE: `$key` in [$section] must be $expected.")
    end

    namespace = value("package", "namespace", String, :required)
    occursin(r"^[A-Za-z_][A-Za-z0-9_]*$", namespace) ||
        fail("$CONFIG_FILE: namespace `$namespace` is not a JavaScript variable name.")
    prefix = value("package", "prefix", String, :required)
    Base.isidentifier(prefix) || fail("$CONFIG_FILE: prefix `$prefix` is not a valid Julia name.")

    repo = value("source", "repo", String, nothing)
    tag = value("source", "tag", String, nothing)
    components_path = value("source", "components", String, nothing)
    metadata = value("source", "metadata", String, nothing)
    given = count(!isnothing, (repo, tag, components_path))
    given in (0, 3) || fail("$CONFIG_FILE: `repo`, `tag` and `components` in [source] go together.")
    given == 3 && metadata !== nothing &&
        fail("$CONFIG_FILE: [source] has both `metadata` and `repo`. Keep the one to read the components from.")

    cdn = value("resources", "cdn", String, nothing)
    if cdn !== nothing
        startswith(cdn, "https://") || fail("$CONFIG_FILE: `cdn` must start with https://.")
        endswith(cdn, "/") || (cdn *= "/")
    end

    types = Dict{String, TypeSpec}()
    for (raw, kind) in get(data, "types", Dict{String, Any}())
        kind in CONFIG_TYPES ||
            fail("$CONFIG_FILE: type `$raw` must be one of ", join(CONFIG_TYPES, ", "), ".")
        types[raw] = TypeSpec(Symbol(kind); raw)
    end

    return Config(
        dir, read_package_name(dir), namespace, prefix,
        value("source", "bundle", String, :required), metadata,
        value("source", "version", String, nothing), repo, tag, components_path,
        value("resources", "main", Vector{String}, :required), cdn,
        value("resources", "async", Vector{String}, String[]),
        value("resources", "dynamic", Vector{String}, String[]),
        value("resources", "ignore", Vector{String}, String[]),
        value("components", "exclude_paths", Vector{String}, String[]),
        value("components", "exclude", Vector{String}, String[]),
        value("components", "rename", Dict, Dict{String, String}()),
        types,
    )
end

function read_package_name(dir)
    path = joinpath(dir, "Project.toml")
    isfile(path) || fail("No Project.toml in $dir. Create the Julia package first.")
    project = parse_toml(path)
    haskey(project, "name") && haskey(project, "uuid") ||
        fail("$path needs a `name` and a `uuid`.")
    haskey(get(project, "deps", Dict()), "DashBase") ||
        fail("$path must list DashBase in [deps]:\nDashBase = \"03207cf0-e2b3-4b91-9ca8-690cf0fb507e\"")
    return project["name"]::String
end

function parse_toml(path)
    data = TOML.tryparsefile(path)
    data isa TOML.ParserError && fail("$path is not valid TOML: ", sprint(showerror, data))
    return data
end

function check_keys(table, allowed, what)
    for key in sort!(collect(keys(table)))
        key in allowed && continue
        near = _closest_name(key, allowed)
        hint = near === nothing ? "Use one of: $(join(sort(allowed), ", "))." : "Did you mean `$near`?"
        fail("$CONFIG_FILE: unknown $what `$key`. $hint")
    end
end

# `*` matches within one folder, `**` across folders.
function glob_regex(pattern::AbstractString)
    io = IOBuffer()
    i = firstindex(pattern)
    while i <= lastindex(pattern)
        rest = SubString(pattern, i)
        if startswith(rest, "**/")
            print(io, "(?:.*/)?"); i += 3
        elseif startswith(rest, "**")
            print(io, ".*"); i += 2
        elseif startswith(rest, "*")
            print(io, "[^/]*"); i += 1
        elseif startswith(rest, "?")
            print(io, "[^/]"); i += 1
        else
            print(io, replace(string(pattern[i]), r"([^A-Za-z0-9_/])" => s"\\\1"))
            i = nextind(pattern, i)
        end
    end
    return Regex("^" * String(take!(io)) * "\$")
end

matches_any(path, patterns) = any(p -> occursin(glob_regex(p), path), patterns)
