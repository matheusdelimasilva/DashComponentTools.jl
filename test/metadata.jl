using DashComponentTools: ReaderNotes, component_paths, glob_regex, read_default, read_type, source_value, type_text

type(; t...) = read_type(JSON.parse(JSON.json(t)), Dict{String, TypeSpec}())
prop(name; t...) = DashComponentTools.PropSpec(name, type(; t...), false, missing, nothing, "")
paths(; t...) = component_paths([prop("x"; t...)])
node = (; name = "node")
shape(; fields...) = (; name = "shape", value = fields)
arrayof(t) = (; name = "arrayOf", value = t)
union(ts...) = (; name = "union", value = ts)

@testset "paths of component-valued props" begin
    @test paths(; node...) == ["x"]
    @test paths(; name = "element") == ["x"]
    @test paths(; name = "string") == []
    @test paths(; shape(label = node, icons = arrayof(node))...) == ["x.icons", "x.label"]
    @test paths(; name = "objectOf", value = node) == ["x{}"]
    @test paths(; name = "objectOf", value = arrayof(node)) == ["x{}"]
    @test paths(; name = "objectOf", value = shape(label = node)) == ["x{}.label"]
    @test paths(; arrayof(node)...) == ["x"]
    # The renderer looks up a prop named `x[]` for that path, so the array itself is listed.
    @test paths(; arrayof(union(node, (; name = "string")))...) == ["x"]
    @test paths(; arrayof(arrayof(node))...) == []
    @test paths(; shape(body = arrayof(arrayof(node)))...) == ["x.body[]"]
    @test paths(; union((; name = "string"), node)...) == ["x"]

    @testset "arrays of objects" begin
        label = shape(value = (; name = "number"), label = node)
        @test paths(; arrayof(label)...) == ["x[]{}"]
        @test paths(; shape(items = arrayof(label))...) == ["x.items[]{}"]
        @test paths(; union(arrayof(label), (; name = "bool"))...) == ["x[]{}"]
        # `[]{}` blanks strings, so arrays that can hold them keep the field.
        @test paths(; arrayof(union(label, (; name = "string")))...) == ["x[].label"]
        @test paths(; union(arrayof(label), arrayof((; name = "string")))...) == ["x[].label"]
        @test paths(; union(arrayof(label), (; name = "any"))...) == ["x[].label"]
        @test paths(; arrayof(shape(a = node, b = node))...) == ["x[].a", "x[].b"]
    end

    @test component_paths([prop("children"; node...), prop("icon"; node...)]) == ["icon"]
end

@testset "values in the metadata" begin
    @test source_value("'left'") == "left"
    @test source_value("\"left\"") == "left"
    @test source_value("2") === 2
    @test source_value("-0.5") === -0.5
    @test source_value("true") === true
    @test source_value("null") === nothing
    @test source_value("{}") === Symbol("{}")
    @test source_value(6) === 6
    @test read_default(JSON.parse("""{"value": "'x'", "computed": false}""")) == ("x", nothing)
    @test isequal(read_default(JSON.parse("""{"value": "{}"}""")), (missing, "{}"))
    @test isequal(read_default(JSON.parse("""{"value": "undefined"}""")), (missing, nothing))
    @test type_text(type(name = "literal", value = "dark")) == "`\"dark\"`"
    @test type_text(type(name = "literal", value = 1)) == "`1`"
    @test type_text(type(name = "enum", value = [(; value = "'a'"), (; value = "null")])) == "`\"a\"` | `nothing`"
    @test type(name = "somethingNew").kind == :unknown
    # Long lists of names that sit next to a plain string are cut.
    long = union((; name = "string"), [(; name = "literal", value = "c$i") for i in 1:20]...)
    @test type_text(type(; long...)) == "String such as " * join(("`\"c$i\"`" for i in 1:5), ", ")
end

@testset "globs" begin
    matches(pattern, path) = occursin(glob_regex(pattern), path)
    @test matches("async-*.js", "async-a.b.js")
    @test !matches("async-*.js", "x/async-a.js")
    @test !matches("a.js", "a-js")
    @test matches("**/fragments/**", "src/ts/fragments/A.tsx")
    @test matches("**/fragments/**", "fragments/A.tsx")
    @test !matches("**/fragments/**", "src/fragments.tsx")
end

@testset "prop rules on Mantine components" begin
    dir = fixture_package()
    config = read_config(dir)
    text = read(joinpath(dir, "metadata.json"), String)
    notes = ReaderNotes()
    components = Dict(c.name => c for c in read_components(text, config, notes))
    find(component, name) = only(p for p in components[component].props if p.name == name)
    names(component) = [p.name for p in components[component].props]

    @test sort(collect(keys(components))) == ["Accordion", "Button", "LineChart", "MantineProvider",
        "MenuTarget", "NumberInput", "Slider", "Title"]
    @test components["Button"].julia_name == :dmc_button
    @test components["Button"].children_props == ["leftSection", "loaderProps.children", "rightSection"]
    @test components["Button"].wildcard_props == ["aria-*", "data-*"]
    @test first(names("Button"), 2) == ["children", "id"]
    @test components["Slider"].children_props == ["label", "marks[]{}", "thumbChildren"]
    @test !("id" in names("MenuTarget"))
    @test all(c -> !any(p -> p.name == "setProps", c.props), values(components))
    @test find("Title", "order").type.choices == 1:6
    @test find("NumberInput", "stepHoldInterval").type.kind == :number
    @test find("Slider", "style").type.kind == :object
    @test !("getRootElement" in names("MantineProvider"))
    @test notes.dropped == ["MantineProvider.getRootElement"]
    @test isempty(notes.uncertain)

    # Without the [types] entry, `style` is kept with one warning for all components.
    config = read_config(fixture_package(config = replace(CONFIG, "MantineStyleProp = \"object\"" => "")))
    notes = ReaderNotes()
    components = Dict(c.name => c for c in read_components(text, config, notes))
    @test find("Slider", "style").type.kind == :unknown
    @test collect(keys(notes.uncertain)) == ["MantineStyleProp"]
    @test "Slider.style" in notes.uncertain["MantineStyleProp"]
    @test length(DashComponentTools.warnings(notes)) == 2
end

@testset "names that clash or are missing" begin
    read_with(config, entries) = read_components(JSON.json(entries), read_config(fixture_package(; config)))
    entry = Dict("props" => Dict("end" => Dict("type" => Dict("name" => "string"))))
    config = replace(CONFIG, "exclude = [\"ChipGroupContext\"]" => "")
    @test occursin("Two files define A: ", message(() -> read_with(config, Dict("a/A.tsx" => entry, "b/A.tsx" => entry))))
    clash = Dict("AbC.tsx" => entry, "Abc.tsx" => entry)
    @test occursin("would both be `dmc_abc`", message(() -> read_with(config, clash)))
    renamed = replace(config, "[types]" => "rename = { AbC = \"dmc_ab_c\" }\n[types]")
    @test [c.julia_name for c in read_with(renamed, clash)] == [:dmc_ab_c, :dmc_abc]
    @test only(read_with(config, Dict("A.tsx" => entry))).props[1].name == "end"
    wrong = replace(config, "[types]" => "rename = { Abd = \"dmc_x\" }\n[types]")
    @test occursin("Did you mean Abc?", message(() -> read_with(wrong, Dict("Abc.tsx" => entry))))
    @test occursin("not valid JSON", message(() -> read_components("{", read_config(fixture_package()))))
end
