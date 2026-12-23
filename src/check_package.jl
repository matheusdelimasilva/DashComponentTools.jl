# Run by check.jl in its own process: check_package.jl <package> <expected.toml> <result.toml>
using Pkg, TOML

function check(mod, expected)
    errors = String[]
    base = getglobal(mod, :DashBase)
    exported = names(mod)
    for c in expected["components"]
        f = Symbol(c["function"])
        if !isdefined(mod, f) || !(f in exported)
            push!(errors, "$f is not exported by $mod")
            continue
        end
        make = getglobal(mod, f)
        component = try
            make()
        catch err
            push!(errors, "$f() fails: " * sprint(showerror, err))
            continue
        end
        if !(component isa base.Component)
            push!(errors, "$f() returns a $(typeof(component)), not a component")
            continue
        end
        base.get_type(component) == c["type"] || push!(errors, "$f() has type $(base.get_type(component))")
        base.get_namespace(component) == expected["namespace"] ||
            push!(errors, "$f() has namespace $(base.get_namespace(component))")
        base.get_available_props(component) == Set(Symbol.(c["props"])) ||
            push!(errors, "$f() does not have the properties in the metadata")
        for w in c["wildcards"]
            hasproperty(component, Symbol(w, "x")) || push!(errors, "$f() does not accept $w*")
        end
        hasmethod(make, Tuple{Any}) == ("children" in c["props"]) ||
            push!(errors, "$f takes children in the wrong case")
    end

    registered = base.main_registry().components
    if !haskey(registered, expected["namespace"])
        push!(errors, "loading $mod does not register its files. Its module needs `__init__() = register_resources()`")
        return errors
    end
    pkg = registered[expected["namespace"]]
    pkg.version == expected["version"] || push!(errors, "the registered version is $(pkg.version)")
    listed = reduce(vcat, (something(r.relative_package_path, String[]) for r in pkg.resources); init = String[])
    for file in setdiff(expected["files"], listed)
        push!(errors, "$file is not registered")
    end
    for file in listed
        isfile(joinpath(pkg.path, file)) || push!(errors, "$file is registered but missing")
    end
    return errors
end

dir, expected_file, result_file = ARGS
expected = TOML.parsefile(expected_file)
# Most runs need nothing new, so try without the network first.
try
    Pkg.offline(true)
    Pkg.instantiate(; io = devnull)
catch
    Pkg.offline(false)
    Pkg.instantiate(; io = devnull)
end
mod = Base.require(Main, Symbol(expected["package"]))
if !isdefined(mod, :register_resources)
    error("src/$(expected["package"]).jl does not include generated.jl. Its module needs:\n",
        "include(\"generated.jl\")\n__init__() = register_resources()")
end
errors = Base.invokelatest(check, mod, expected)
open(io -> TOML.print(io, Dict("errors" => errors)), result_file, "w")
