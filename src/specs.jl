struct TypeSpec
    # :string, :number, :bool, :literal, :enum, :array, :tuple, :object, :shape, :union, :node,
    # :func, :any or :unknown
    kind::Symbol
    # Union members, tuple elements, or the one item type of an array or object. Empty if unknown.
    variants::Vector{TypeSpec}
    # Shape fields, in source order.
    fields::Vector{Pair{String, TypeSpec}}
    # Enum and literal values. A `Symbol` is source text that is not a plain value.
    choices::Vector{Any}
    # Original type text.
    raw::String
end

TypeSpec(kind::Symbol; variants = TypeSpec[], fields = Pair{String, TypeSpec}[], choices = Any[], raw = "") =
    TypeSpec(kind, variants, fields, choices, raw)

struct PropSpec
    name::String
    type::TypeSpec
    required::Bool
    default::Any                          # parsed value, or `missing`
    default_raw::Union{Nothing, String}   # source text of a default that is not a plain value
    description::String
end

struct ComponentSpec
    name::String                          # JS export name
    julia_name::Symbol
    props::Vector{PropSpec}               # `children` and `id` first, then by name
    wildcard_props::Vector{String}        # such as "data-*"
    children_props::Vector{String}        # paths that can hold components, without `children`
    description::String
end

struct ResourceSpec
    file::String                          # relative to the bundle folder, with `/`
    type::Symbol                          # :js or :css
    loading::Symbol                       # :main, :async or :dynamic
    url::Union{Nothing, String}
    sha256::String
end

struct PackageSpec
    name::String
    namespace::String
    upstream_version::String
    components::Vector{ComponentSpec}     # by Julia name
    resources::Vector{ResourceSpec}       # main files in config order, then the others by name
end

"""
    ComponentToolsError

A problem with a component package or its config that the message explains how to fix.
"""
struct ComponentToolsError <: Exception
    message::String
end

Base.showerror(io::IO, e::ComponentToolsError) = print(io, e.message)

fail(message...) = throw(ComponentToolsError(string(message...)))

# "a, b, c and 4 more"
function shorten(items, limit = 5)
    length(items) <= limit && return join(items, ", ")
    return string(join(first(items, limit), ", "), " and ", length(items) - limit, " more")
end
