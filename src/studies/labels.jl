"""
    Label(text, unit="", scale=1.0)

How a parameter or a quantity prints and is drawn: its text, its unit, and the factor that
takes a value to that unit, as in `Label("Power per plate", "kW", 1e-3)` for a power in watts.
"""
struct Label
    text::String
    unit::String
    scale::Float64
end
Label(text, unit="") = Label(text, unit, 1.0)

"""
    _number(x) -> String

`x` to four significant digits, with no trailing `.0`.
"""
_number(x) = _exactly(round(x; sigdigits=4))
_exactly(x) = replace(string(x), r"\.0$" => "")

"""
    _in_unit(label, value; given=false) -> String

A value in the unit of its label: to four digits, or for a value the user gave, such as a limit,
as it was `given`.
"""
_in_unit(l::Label, value; given=false) =
    strip("$(given ? _as_given(value * l.scale) : _number(value * l.scale)) $(l.unit)")

# Ten digits drop only what the scale's own rounding adds, as in 0.0024 * 1e3.
_as_given(x) = _exactly(round(x; sigdigits=10))

"""
    _fullname(key) -> String

The name of a parameter or a quantity with its components, such as `cell.ch.T`, or
`cell.ch.T[1]` for one element of it.
"""
_fullname(key::Symbol) = string(key)
_fullname(key::Function) = string(nameof(key))
function _fullname(key)
    whole = replace(string(key), "(t)" => "", "₊" => ".", r"\[\d+:.*$" => "")
    return replace(whole, r"^\((.*)\)" => s"\1")
end

"""
    _column(key) -> Symbol

The column of a table that holds the parameter or quantity `key`: its full name, so that two
components' parameters of the same name stay apart, with `_` for the dots.
"""
_column(key) = Symbol(replace(_fullname(key), "." => "_"))

_same(a, b) = isequal(Symbolics.unwrap(a), Symbolics.unwrap(b))

"""
    _lookup(pairs, key, default)

The value `pairs` gives `key`, which may be symbolic, or `default`.
"""
function _lookup(pairs, key, default)
    i = findfirst(p -> _same(first(p), key), pairs)
    return isnothing(i) ? default : last(pairs[i])
end

_pairs(p::Pair) = Pair[p]
_pairs(ps) = collect(Pair, ps)

"""
    _values_text(values) -> String

The values of a parameter, or the ends of them and how many there are past eight.
"""
function _values_text(values)
    length(values) > 8 || return join(_number.(values), ", ")
    return "$(_number(first(values))) to $(_number(last(values))), $(length(values)) values"
end
