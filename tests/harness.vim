vim9script
# Shared by tests/test_*.vim: tests/run.sh sources this file before each of them.
#
#   g:Check(description, condition)          one assertion
#   g:Equal(description, expected, actual)   an assertion that shows both values when it fails
#   g:RunTest(Function)                      run the test function, write the result file, quit Vim
#   g:WaitFor(Condition, limit_ms)           wait until the condition holds: true, or false after the limit
#
# The result file ($TEST_RESULT) holds "ok" and the number of assertions, or one line per failure. A test that
# never gets to write it (Vim error outside the function, hang) is reported as failed by run.sh.

var failures: list<string> = []
var checks = 0

def g:Check(description: string, condition: bool)
    checks += 1
    if !condition
        failures->add(description)
    endif
enddef

def g:Equal(description: string, expected: any, actual: any)
    checks += 1
    if type(expected) != type(actual) || expected != actual
        failures->add($'{description}: expected {string(expected)}, got {string(actual)}')
    endif
enddef

# What happens outside of Vim (a language server answers, a job ends) arrives while Vim sleeps.
def g:WaitFor(Condition: func(): bool, limit_ms: number = 10000): bool
    const step_ms = 50
    var waited = 0
    while waited < limit_ms
        if Condition()
            return true
        endif
        execute $'sleep {step_ms}m'
        waited += step_ms
    endwhile
    return false
enddef

def g:RunTest(Function: func)
    try
        Function()
    catch
        failures->add($'exception: {v:exception} at {v:throwpoint}')
    endtry
    writefile(empty(failures) ? ['ok', string(checks)] : failures, $TEST_RESULT)
    qall!
enddef