# Replaces the generated files of a package as one step: all of them, or none.

# Generated files on disk that were not written by the last run. `new` maps paths to checksums.
# A file that already has its new content is fine, so a run that was cut off can be repeated.
function changed_by_hand(dir, old::AbstractDict, new::AbstractDict)
    changed = String[]
    for file in sort!(collect(union(keys(old), keys(new))))
        path = joinpath(dir, file)
        ispath(path) || continue
        isfile(path) && !islink(path) || fail("$path is not a regular file.")
        sha = sha256_file(path)
        sha == get(old, file, nothing) || sha == get(new, file, nothing) || push!(changed, file)
    end
    return changed
end

"""
Move `written` from `staged` into `dir` and delete `removed`, in order. The old files wait in
`backup`. If a step fails, everything is put back and the error is thrown again.
"""
function replace_files(dir, staged, backup, written, removed)
    touched = String[]
    try
        for file in [removed; written]
            target = joinpath(dir, file)
            push!(touched, file)
            if isfile(target)
                mkpath(dirname(joinpath(backup, file)))
                mv(target, joinpath(backup, file))
            end
            if file in written
                mkpath(dirname(target))
                mv(joinpath(staged, file), target)
            end
        end
    catch err
        lost = String[]
        for file in reverse(touched)
            try
                restore(joinpath(dir, file), joinpath(backup, file))
            catch
                push!(lost, file)
            end
        end
        isempty(lost) && rethrow()
        throw(RollbackError(backup, lost, err))
    end
end

function restore(target, saved)
    if !isfile(saved)
        rm(target; force = true)
    elseif !isfile(target) || sha256_file(target) != sha256_file(saved)
        mkpath(dirname(target))
        mv(saved, target; force = true)
    end
end

struct RollbackError <: Exception
    backup::String
    files::Vector{String}
    cause::Any
end

function Base.showerror(io::IO, e::RollbackError)
    println(io, "Replacing the generated files failed, and these could not be put back: ", join(e.files, ", "))
    println(io, "The old versions are in ", e.backup)
    print(io, "Cause: ")
    showerror(io, e.cause)
end
