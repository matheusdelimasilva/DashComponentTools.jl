const LOCK_FILE = "DashComponents.lock"
const LOCK_VERSION = 1

function read_lock(dir)
    path = joinpath(dir, LOCK_FILE)
    isfile(path) || return Dict{String, Any}()
    lock = TOML.tryparsefile(path)
    lock isa TOML.ParserError && fail("$path is not valid TOML. Restore it from version control or delete it.")
    get(lock, "lock_version", nothing) == LOCK_VERSION ||
        fail("$path was written by another version of DashComponentTools. Delete it and generate again.")
    for file in keys(get(lock, "files", Dict()))
        is_generated_path(file) || fail("$path lists a file outside src/generated.jl and deps/: $file")
    end
    return lock
end

# The lock file can come from anywhere, and the files it lists can be deleted.
is_generated_path(file) =
    file == GENERATED_FILE || (startswith(file, "deps/") && !any(in(("", ".", "..")), split(file, '/')) &&
        !occursin('\\', file))

function render_lock(inputs, exports, files)
    lock = Dict{String, Any}(
        "lock_version" => LOCK_VERSION,
        "tools" => Dict(
            "version" => string(pkgversion(@__MODULE__)),
            "dash" => DASH_VERSION,
            "dash_commit" => DASH_COMMIT,
            "react" => REACT_VERSION,
            "metadata_schema" => METADATA_SCHEMA),
        "inputs" => inputs,
        "exports" => exports,
        "files" => files)
    return "# Written by DashComponentTools. Do not edit.\n\n" * sprint(io -> TOML.print(io, lock; sorted = true))
end
