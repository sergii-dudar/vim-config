vim9script
# autoload/modules/java/move.vim without a language server: which tests follow a class or a package, and what
# is refused. The moves themselves need jdtls: tests/test_java.vim.

import autoload 'modules/java/move.vim'

def Relative(pairs: list<list<string>>): list<list<string>>
    const root = getcwd() .. '/'
    return pairs->mapnew((_, pair) => pair->mapnew((_, path) => path->substitute('^' .. escape(root, '.'), '', '')))
enddef

def Test()
    const root = getcwd()
    for dir in ['shop/src/main/java/com/acme/order', 'shop/src/test/java/com/acme/order', 'shop/src/integrationTest/java/com/acme/order',
            'shop/src/test/java/com/acme/billing', 'other/src/test/java/com/acme/order']
        mkdir(dir, 'p')
    endfor
    for file in ['shop/src/main/java/com/acme/order/Order.java', 'shop/src/test/java/com/acme/order/OrderTest.java',
            'shop/src/test/java/com/acme/order/OrderTests.java', 'shop/src/test/java/com/acme/order/OrderServiceTest.java',
            'shop/src/integrationTest/java/com/acme/order/OrderIT.java', 'other/src/test/java/com/acme/order/OrderTest.java']
        writefile(['// ' .. file], file)
    endfor
    const order = root .. '/shop/src/main/java/com/acme/order'
    const billing = root .. '/shop/src/main/java/com/acme/billing'

    g:Equal('a class that is renamed: its tests in every test source set of the module, nothing else', [
        ['shop/src/integrationTest/java/com/acme/order/OrderIT.java', 'shop/src/integrationTest/java/com/acme/order/PurchaseIT.java'],
        ['shop/src/test/java/com/acme/order/OrderTest.java', 'shop/src/test/java/com/acme/order/PurchaseTest.java'],
        ['shop/src/test/java/com/acme/order/OrderTests.java', 'shop/src/test/java/com/acme/order/PurchaseTests.java'],
    ], Relative(move.Mirrors(order .. '/Order.java', order .. '/Purchase.java'))->sort())
    g:Equal('a class that is moved: into the same package of the tests', [
        ['shop/src/test/java/com/acme/order/OrderTest.java', 'shop/src/test/java/com/acme/billing/OrderTest.java'],
    ], Relative(move.Mirrors(order .. '/Order.java', billing .. '/Order.java'))->filter((_, pair) => pair[0] =~# '/OrderTest\.java$'))
    g:Equal('a package: its test packages', [
        ['shop/src/integrationTest/java/com/acme/order', 'shop/src/integrationTest/java/com/acme/sales'],
        ['shop/src/test/java/com/acme/order', 'shop/src/test/java/com/acme/sales'],
    ], Relative(move.Mirrors(order, root .. '/shop/src/main/java/com/acme/sales'))->sort())
    g:Equal('a test class has no tests of its own', [],
        move.Mirrors(root .. '/shop/src/test/java/com/acme/order/OrderTest.java', root .. '/shop/src/test/java/com/acme/order/XTest.java'))
    g:Equal('a class without tests', [], move.Mirrors(order .. '/Nothing.java', order .. '/Else.java'))
    g:Equal('not across modules', [], move.Mirrors(order .. '/Order.java', root .. '/other/src/main/java/com/acme/order/Order.java'))

    # what is refused before anything is touched
    g:Check('no jdtls: nothing is moved', !move.Move(order .. '/Order.java', order .. '/Purchase.java'))
    g:Check('the file is where it was', filereadable(order .. '/Order.java') && !filereadable(order .. '/Purchase.java'))
    g:Check('it says that jdtls is needed', g:utils#notify#History()->join("\n") =~# 'jdtls is not running')
    g:Check('a file that does not exist', !move.Move(order .. '/Nope.java', order .. '/Else.java'))
    g:Check('a target that exists', !move.Move(order .. '/Order.java', root .. '/shop/src/test/java/com/acme/order/OrderTest.java'))
    g:Check('the same path', !move.Move(order .. '/Order.java', order .. '/Order.java'))

    # a path that was typed can be anything
    const Refused = (from: string, to: string, why: string): bool =>
        !move.Move(from, to) && g:utils#notify#History()[-1] =~# why
    g:Check('a package into itself', Refused(order, order .. '/inner', 'cannot be moved into itself'))
    g:Check('a package to a file name', Refused(order, root .. '/shop/src/main/java/com/acme/Sales.java', 'not to a .java file'))
    g:Check('a class to a directory', Refused(order .. '/Order.java', billing, 'must end in .java'))
    g:Check('not a package name', Refused(order .. '/Order.java', root .. '/shop/src/main/java/com/acme/bad.name/Order.java', '"bad.name" is not a package name'))
    g:Check('not a class name', Refused(order .. '/Order.java', order .. '/my-order.java', '"my-order" is not a class name'))
    g:Check('out of the sources', Refused(order .. '/Order.java', root .. '/shop/Order.java', 'inside a Java source directory'))
    g:Check('nothing was made on the way', !isdirectory(root .. '/shop/src/main/java/com/acme/bad.name') && !isdirectory(billing))
enddef

g:RunTest(Test)