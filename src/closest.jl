# The name in `names` closest to `name`, or `nothing` if none is close. Ignores case and `_`.
function _closest_name(name, names)
    plain(s) = collect(replace(lowercase(String(s)), "_" => ""))
    target = plain(name)
    best, best_distance = nothing, max(1, length(target) ÷ 3) + 1
    for candidate in names
        distance = _edit_distance(target, plain(candidate))
        if distance < best_distance
            best, best_distance = candidate, distance
        end
    end
    return best
end

# Insertions, deletions, substitutions and swaps of neighbours needed to turn `a` into `b`.
function _edit_distance(a, b)
    d = zeros(Int, length(a) + 1, length(b) + 1)
    d[:, 1] = 0:length(a)
    d[1, :] = 0:length(b)
    for i in eachindex(a), j in eachindex(b)
        cost = a[i] == b[j] ? 0 : 1
        d[i + 1, j + 1] = min(d[i, j + 1] + 1, d[i + 1, j] + 1, d[i, j] + cost)
        if i > 1 && j > 1 && a[i] == b[j - 1] && a[i - 1] == b[j]
            d[i + 1, j + 1] = min(d[i + 1, j + 1], d[i - 1, j - 1] + 1)
        end
    end
    return d[end, end]
end
