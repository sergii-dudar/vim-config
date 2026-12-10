vim9script
# Decode base64 / JWT text from the visual selection into a bottom scratch split (lua/utils/decode-util.lua).
#
# • DecodeBase64 — lenient base64 decode (standard + URL-safe alphabet, unpadded, line-wrapped) to bytes
# • DecodeJwt — split a compact JWS/JWE and decode its JSON header/payload
# • Decode — classify cleaned text as "jwt" / "jwe" / "base64" and decode it
# • TimeClaimLines — human-readable `iat` / `nbf` / `exp` comment lines
# • Render — lines + filetype shown for a decode result
# • DecodeSelection — decode the last visual selection into a scratch split (`q` closes it)

import autoload 'utils/json.vim'
import autoload 'utils/buffer.vim'
import autoload 'utils/notify.vim'

const time_claims = ['iat', 'nbf', 'exp', 'auth_time']
const jwt_part = '[A-Za-z0-9_-]'
const jws_pattern = $'^\({jwt_part}\+\)\.\({jwt_part}\+\)\.\({jwt_part}*\)$'
const jwe_pattern = $'^\({jwt_part}\+\)\.{jwt_part}*\.{jwt_part}*\.{jwt_part}*\.{jwt_part}*$'

# Join line-wrapped text (PEM-style base64, tokens wrapped in logs): drop line breaks and the indentation
# around them. Spaces inside a line are kept on purpose, so prose such as "plain words" is not taken for base64.
def JoinWrappedLines(text: string): string
    return trim(text)->substitute('\s*[\r\n]\s*', '', 'g')
enddef

# Strip what usually gets selected together with a token: line wraps, quotes and a `Bearer ` prefix.
def CleanInput(text: string): string
    var cleaned = trim(text)
    const quote = cleaned[0]
    if strcharlen(cleaned) >= 2 && ['"', "'", '`']->index(quote) >= 0 && cleaned[-1] == quote
        cleaned = trim(cleaned[1 : -2])
    endif
    return JoinWrappedLines(cleaned->substitute('^[Bb]earer\s\+', '', ''))
enddef

# Base64 in the strict standard alphabet with padding, '' when the text cannot be base64.
def NormalizeBase64(text: string): string
    var normalized = text->tr('-_', '+/')->substitute('=\+$', '', '')
    if empty(normalized) || normalized =~ '[^A-Za-z0-9+/]'
        return ''
    endif
    const remainder = len(normalized) % 4
    if remainder == 1
        return ''
    endif
    return normalized .. repeat('=', remainder > 0 ? 4 - remainder : 0)
enddef

# Returns the decoded bytes; `null_blob` when the text is not base64.
export def DecodeBase64(text: string): blob
    const normalized = NormalizeBase64(JoinWrappedLines(text))
    if empty(normalized)
        return null_blob
    endif
    try
        return base64_decode(normalized)
    catch
        return null_blob
    endtry
enddef

def IsValidUtf8(data: blob): bool
    var index = 0
    const length = len(data)
    while index < length
        const lead = data[index]
        var continuation_count: number
        if lead < 0x80
            continuation_count = 0
        elseif lead >= 0xC2 && lead <= 0xDF
            continuation_count = 1
        elseif lead >= 0xE0 && lead <= 0xEF
            continuation_count = 2
        elseif lead >= 0xF0 && lead <= 0xF4
            continuation_count = 3
        else
            return false
        endif
        for offset in range(1, continuation_count)
            if index + offset >= length || data[index + offset] < 0x80 || data[index + offset] > 0xBF
                return false
            endif
        endfor
        index += continuation_count + 1
    endwhile
    return true
enddef

# Binary when it holds control bytes or is not valid UTF-8 (keys, hashes, random secrets).
def IsBinary(data: blob): bool
    for byte in data
        if byte < 9 || byte == 11 || byte == 12 || (byte >= 14 && byte <= 31)
            return true
        endif
    endfor
    return !IsValidUtf8(data)
enddef

def Text(data: blob): string
    return blob2str(data)->join("\n")
enddef

def IsContainer(value: any): bool
    return [v:t_dict, v:t_list]->index(type(value)) >= 0
enddef

# The decoded value when the text is a JSON object or array, v:null otherwise (check with IsContainer).
def DecodeJsonContainer(text: string): any
    try
        const decoded = json_decode(text)
        return IsContainer(decoded) ? decoded : null
    catch
        return null
    endtry
enddef

def LooksLikeJson(text: string): bool
    return (text[0] == '{' && text[-1] == '}') || (text[0] == '[' && text[-1] == ']')
enddef

# Decode a compact JWS (3 parts) or JWE (5 parts); an empty dictionary when the text is not one.
# Result: kind ('jwt' | 'jwe'), header (dict), header_text; for a jwt also payload (dict or v:null),
# payload_text ('' when not valid base64), payload_valid, signature.
export def DecodeJwt(text: string): dict<any>
    var kind = 'jwt'
    var parts = matchlist(text, jws_pattern)
    if empty(parts)
        kind = 'jwe'
        parts = matchlist(text, jwe_pattern)
    endif
    if empty(parts)
        return {}
    endif

    const header_bytes = DecodeBase64(parts[1])
    if header_bytes == null_blob || IsBinary(header_bytes)
        return {}
    endif
    const header_text = Text(header_bytes)
    const header = DecodeJsonContainer(header_text)
    if type(header) != v:t_dict
        return {}
    endif

    var result: dict<any> = {kind: kind, header: header, header_text: header_text}
    if kind == 'jwt'
        const payload_bytes = DecodeBase64(parts[2])
        result.payload_valid = payload_bytes != null_blob
        result.payload_text = result.payload_valid ? Text(payload_bytes) : ''
        result.payload = result.payload_valid ? DecodeJsonContainer(result.payload_text) : null
        result.signature = parts[3]
    endif
    return result
enddef

# Classify and decode text; an empty dictionary when it is neither a JWT nor base64.
# A base64 result is {kind: 'base64', decoded: blob}.
export def Decode(text: string): dict<any>
    const cleaned = CleanInput(text)
    if empty(cleaned)
        return {}
    endif
    const jwt = DecodeJwt(cleaned)
    if !empty(jwt)
        return jwt
    endif
    const decoded = DecodeBase64(cleaned)
    if decoded == null_blob
        return {}
    endif
    return {kind: 'base64', decoded: decoded}
enddef

# Seconds as at most two units, e.g. "1h 5m", "2d 3h", "42s".
def HumanDuration(duration: number): string
    var seconds = duration
    if seconds < 60
        return $'{seconds}s'
    endif
    var parts: list<string> = []
    for [unit, size] in [['d', 86400], ['h', 3600], ['m', 60]]
        const count = seconds / size
        if count > 0
            parts->add($'{count}{unit}')
            seconds -= count * size
        endif
        if len(parts) == 2
            break
        endif
    endfor
    return parts->join(' ')
enddef

# Epoch seconds as an ISO 8601 UTC time. Computed here: strftime() only knows the local time zone.
def UtcTime(epoch: number): string
    const days = epoch / 86400
    const rest = epoch % 86400
    # civil date from the day number (Howard Hinnant's days_from_civil, inverted)
    const z = days + 719468
    const era = (z >= 0 ? z : z - 146096) / 146097
    const day_of_era = z - era * 146097
    const year_of_era = (day_of_era - day_of_era / 1460 + day_of_era / 36524 - day_of_era / 146096) / 365
    const day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100)
    const month_index = (5 * day_of_year + 2) / 153
    const day = day_of_year - (153 * month_index + 2) / 5 + 1
    const month = month_index < 10 ? month_index + 3 : month_index - 9
    const year = year_of_era + era * 400 + (month <= 2 ? 1 : 0)
    return printf('%04d-%02d-%02dT%02d:%02d:%02dZ', year, month, day, rest / 3600, rest % 3600 / 60, rest % 60)
enddef

# Comment lines describing the payload time claims (UTC + relative to now). Millisecond stamps are accepted.
export def TimeClaimLines(payload: dict<any>, now: number = localtime()): list<string>
    var lines: list<string> = []
    for claim in time_claims
        const value = get(payload, claim, null)
        if [v:t_number, v:t_float]->index(type(value)) < 0
            continue
        endif
        const seconds = value > 1.0e11 ? float2nr(value / 1000) : float2nr(value)
        const delta = seconds - now
        var relative: string
        if delta == 0
            relative = 'now'
        elseif claim == 'exp'
            relative = delta > 0 ? $'expires in {HumanDuration(delta)}' : $'EXPIRED {HumanDuration(-delta)} ago'
        else
            relative = delta > 0 ? $'in {HumanDuration(delta)}' : $'{HumanDuration(-delta)} ago'
        endif
        lines->add($'// {claim}: {UtcTime(seconds)} ({relative})')
    endfor
    return lines
enddef

def JsonLines(text: string): list<string>
    return trim(json.Format(text))->split("\n")
enddef

# Bytes in `xxd` layout, so that the `xxd` syntax highlights them.
def HexDumpLines(data: blob): list<string>
    var lines: list<string> = []
    const length = len(data)
    var offset = 0
    while offset < length
        var groups: list<string> = []
        var ascii = ''
        var group = ''
        for index in range(offset, min([offset + 15, length - 1]))
            const byte = data[index]
            group ..= printf('%02x', byte)
            if len(group) == 4
                groups->add(group)
                group = ''
            endif
            ascii ..= byte >= 32 && byte <= 126 ? nr2char(byte) : '.'
        endfor
        if !empty(group)
            groups->add(group)
        endif
        lines->add(printf('%08x: %-39s  %s', offset, groups->join(' '), ascii))
        offset += 16
    endwhile
    return lines
enddef

# The lines and the filetype shown in the split for a decode result.
export def Render(result: dict<any>, now: number = localtime()): list<any>
    if result.kind == 'base64'
        const decoded: blob = result.decoded
        if IsBinary(decoded)
            return [HexDumpLines(decoded), 'xxd']
        endif
        const text = Text(decoded)
        const trimmed = trim(text)
        if LooksLikeJson(trimmed) && IsContainer(DecodeJsonContainer(trimmed))
            return [JsonLines(trimmed), 'json']
        endif
        return [text->split("\n", true), 'text']
    endif

    var lines = ['// header'] + JsonLines(result.header_text)
    if result.kind == 'jwe'
        lines->add('// JWE: the payload is encrypted, only the header can be decoded')
        return [lines, 'json5']
    endif

    lines->add('// payload')
    if type(result.payload) == v:t_dict
        lines->extend(JsonLines(result.payload_text))
        lines->extend(TimeClaimLines(result.payload, now))
    elseif type(result.payload) == v:t_list
        lines->extend(JsonLines(result.payload_text))
    elseif result.payload_valid
        lines->extend(result.payload_text->split("\n", true))
    else
        lines->add('// payload is not valid base64')
    endif

    lines->add($'// signature ({len(result.signature)} chars)')
    lines->add(empty(result.signature) ? '// (none, unsigned token)' : result.signature)
    return [lines, 'json5']
enddef

# Decode the last visual selection (JWT or base64) into a scratch split below.
export def DecodeSelection()
    const result = Decode(buffer.SelectedText()->join("\n"))
    if empty(result)
        notify.Warn('Selection is neither a JWT nor base64')
        return
    endif
    const [lines, filetype] = Render(result)
    buffer.OpenScratchSplit(lines, {
        filetype: filetype,
        max_height: max([10, &lines / 2]),
        name: $'decoded-{result.kind}',
    })
enddef