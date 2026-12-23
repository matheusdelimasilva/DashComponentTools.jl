# Reads the JSON written by Dash's extract-meta.js into specs.

"""
What the reader noticed. `uncertain` maps a type's text to the props that have it, for props kept
although only functions were found in their type. `dropped` lists the function-only props.
"""
struct ReaderNotes
    uncertain::Dict{String, Vector{String}}
    dropped::Vector{String}
    messages::Vector{String}
end

ReaderNotes() = ReaderNotes(Dict{String, Vector{String}}(), String[], String[])

function read_components(text::AbstractString, config::Config, notes = ReaderNotes())
    metadata = try
        JSON.parse(text)
    catch err
        fail("The component metadata is not valid JSON: ", first(split(sprint(showerror, err), '\n')))
    end
    metadata isa AbstractDict || fail("The component metadata must be a JSON object.")

    sources = Dict{String, String}()   # component name => source file
    components = ComponentSpec[]
    for (key, entry) in pairs(metadata)
        path = String(key)
        matches_any(path, config.exclude_paths) && continue
        name = String(first(split(basename(path), '.')))
        name in config.exclude && continue
        haskey(sources, name) && fail(
            "Two files define $name: $(sources[name]) and $path. ",
            "Exclude one with `exclude_paths` in $CONFIG_FILE.")
        sources[name] = path
        push!(components, read_component(name, entry, config, notes))
    end
    isempty(components) && fail("The component metadata has no components left after the exclude rules.")

    by_julia_name = Dict{Symbol, String}()
    for c in components
        haskey(by_julia_name, c.julia_name) && fail(
            "$(by_julia_name[c.julia_name]) and $(c.name) would both be `$(c.julia_name)` in Julia. ",
            "Rename one in $CONFIG_FILE:\n[components.rename]\n$(c.name) = \"...\"")
        by_julia_name[c.julia_name] = c.name
    end
    for name in sort!(collect(keys(config.rename)))
        haskey(sources, name) || fail(
            "$CONFIG_FILE renames $name, which is not a component.", did_you_mean(name, keys(sources)))
    end
    all_names = Set(String(first(split(basename(String(k)), '.'))) for k in keys(metadata))
    for name in config.exclude
        name in all_names || push!(notes.messages, "$CONFIG_FILE excludes $name, which is not in the metadata.")
    end
    return sort!(components; by = c -> String(c.julia_name))
end

function did_you_mean(name, names)
    near = _closest_name(name, sort!(collect(names)))
    return near === nothing ? "" : " Did you mean $near?"
end

function read_component(name, entry, config, notes)
    julia_name = get(config.rename, name, string(config.prefix, "_", lowercase(name)))
    Base.isidentifier(julia_name) || fail("`$julia_name`, for $name, is not a valid Julia name.")

    props = PropSpec[]
    wildcards = String[]
    for (key, p) in pairs(get(entry, "props", Dict{String, Any}()))
        prop = String(key)
        if endswith(prop, "-*")
            push!(wildcards, prop)
            continue
        end
        prop == "setProps" && continue
        type = read_type(get(p, "type", nothing), config.types)
        if type.kind == :func
            push!(notes.dropped, "$name.$prop")
            continue
        elseif only_functions(type)
            push!(get!(notes.uncertain, type.raw, String[]), "$name.$prop")
            type = TypeSpec(:unknown; raw = type.raw)
        else
            type = without_functions(type)
        end
        default, default_raw = read_default(get(p, "defaultValue", nothing))
        push!(props, PropSpec(
            prop, type, get(p, "required", false) === true, default, default_raw,
            clean_text(get(p, "description", ""))))
    end
    sort!(props; by = p -> (p.name != "children", p.name != "id", p.name))
    return ComponentSpec(
        name, Symbol(julia_name), props, sort!(wildcards), component_paths(props),
        clean_text(get(entry, "description", "")))
end

clean_text(::Nothing) = ""
clean_text(s) = String(strip(join(rstrip.(split(replace(String(s), "\r\n" => "\n", '\r' => '\n'), '\n')), '\n')))

const SIMPLE_KINDS = Dict(
    "string" => :string, "number" => :number, "bool" => :bool, "array" => :array, "object" => :object,
    "node" => :node, "element" => :node, "func" => :func, "any" => :any,
)

read_type(::Nothing, overrides) = TypeSpec(:unknown)

function read_type(t, overrides)
    name = String(get(t, "name", ""))
    raw = String(something(get(t, "raw", nothing), name))
    haskey(overrides, raw) && return overrides[raw]
    haskey(SIMPLE_KINDS, name) && return TypeSpec(SIMPLE_KINDS[name]; raw)
    value = get(t, "value", nothing)
    if name in ("arrayOf", "objectOf") && value isa AbstractDict
        kind = name == "arrayOf" ? :array : :object
        return TypeSpec(kind; variants = [read_type(value, overrides)], raw)
    elseif name in ("shape", "exact") && value isa AbstractDict
        fields = Pair{String, TypeSpec}[String(k) => read_type(v, overrides) for (k, v) in pairs(value)]
        return isempty(fields) ? TypeSpec(:object; raw) : TypeSpec(:shape; fields, raw)
    elseif name == "union" && value isa AbstractVector
        return TypeSpec(:union; variants = TypeSpec[read_type(v, overrides) for v in value], raw)
    elseif name == "tuple" && get(t, "elements", nothing) isa AbstractVector
        return TypeSpec(:tuple; variants = TypeSpec[read_type(v, overrides) for v in t["elements"]], raw)
    elseif name == "enum" && value isa AbstractVector
        return TypeSpec(:enum; choices = Any[source_value(v["value"]) for v in value], raw)
    elseif name == "literal" && value !== nothing
        choice = value isa AbstractString && !is_quoted(value) ? String(value) : source_value(value)
        return TypeSpec(:literal; choices = Any[choice], raw)
    end
    return TypeSpec(:unknown; raw)
end

is_quoted(s) = length(s) >= 2 && first(s) in ('\'', '"') && last(s) == first(s)

# Source text such as `'left'`, `2` or `null` as a value. Other source text comes back as a `Symbol`.
source_value(v) = v
function source_value(source::AbstractString)
    s = strip(source)
    is_quoted(s) && return String(chop(s; head = 1, tail = 1))
    s == "true" && return true
    s == "false" && return false
    s == "null" && return nothing
    occursin(r"^-?\d+$", s) && return something(tryparse(Int, s), Symbol(s))
    occursin(r"^-?\d*\.?\d+(?:[eE][+-]?\d+)?$", s) && return something(tryparse(Float64, s), Symbol(s))
    return Symbol(s)
end

read_default(::Nothing) = (missing, nothing)
function read_default(d)
    source = d isa AbstractDict ? get(d, "value", nothing) : d
    source === nothing && return (missing, nothing)
    source == "undefined" && return (missing, nothing)
    v = source_value(source)
    return v isa Symbol ? (missing, String(source)) : (v, nothing)
end

only_functions(t::TypeSpec) =
    t.kind == :union && !isempty(t.variants) && all(v -> v.kind == :func || only_functions(v), t.variants)

# Functions cannot be sent from Julia, so they are no option in a union.
function without_functions(t::TypeSpec)
    t.kind == :union || return t
    kept = TypeSpec[without_functions(v) for v in t.variants if v.kind != :func && !only_functions(v)]
    length(kept) == length(t.variants) && return t
    return length(kept) == 1 ? only(kept) : TypeSpec(:union; variants = kept, raw = t.raw)
end

# Paths of the props that can hold components, in the form dash-renderer reads: `icon`,
# `loader.label`, `slots{}`, `options[].label`. `children` is always converted, so it is not listed.
function component_paths(props::Vector{PropSpec})
    paths = String[]
    for p in props
        p.name == "children" || collect_paths!(paths, p.type, p.name, true)
    end
    return sort!(unique!(paths))
end

# `only_items` is false when the value can also be another kind of array.
function collect_paths!(paths, t::TypeSpec, base, only_items)
    if t.kind == :node
        push!(paths, base)
    elseif t.kind == :shape
        for (field, type) in t.fields
            occursin(r"[.\[\]{}]", field) || collect_paths!(paths, type, "$base.$field", true)
        end
    elseif t.kind == :union
        arrays = count(v -> v.kind in (:array, :tuple, :any, :unknown), t.variants)
        for v in t.variants
            collect_paths!(paths, v, base, only_items && arrays <= 1)
        end
    elseif t.kind == :object && !isempty(t.variants)
        collect_paths!(paths, only(t.variants), base * "{}", true)
    elseif t.kind == :array && !isempty(t.variants)
        item = only(t.variants)
        members = flat_members(item)
        # dash-renderer converts every component in an array of components and other values.
        any(m -> m.kind == :node, members) && push!(paths, base)
        inner = String[]
        for m in members
            m.kind == :node || collect_paths!(inner, m, base * "[]", length(members) == 1)
        end
        # A path ending in `[]`, for an array of arrays, only works below the top level.
        filter!(p -> !endswith(p, "[]") || occursin('.', p), inner)
        # dash-renderer decides from the first item whether to convert `items[].field`, so a
        # component in a later item fails. It checks every item for `items[]{}`, but that form
        # blanks strings and numbers, so it needs an array that holds only objects.
        every_item = only_items && item.kind == :shape && !occursin(r"[\[{]", base) &&
            length(inner) == 1 && occursin(r"^\[\]\.[^.\[\]{}]+$", chopprefix(inner[1], base))
        append!(paths, every_item ? [base * "[]{}"] : inner)
    end
    return paths
end

flat_members(t) = t.kind == :union ? reduce(vcat, flat_members.(t.variants); init = TypeSpec[]) : [t]
