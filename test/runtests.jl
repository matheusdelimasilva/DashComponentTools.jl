# Pkg.test("DashComponentTools"; test_args = ["metadata", "config"]) runs only those files.
# "libraries" generates packages from the published libraries. It needs the network, so it only
# runs when named.
include("setup.jl")

@testset "$file" for file in (isempty(ARGS) ? ["metadata", "config", "generate", "aqua"] : ARGS)
    include("$file.jl")
end
