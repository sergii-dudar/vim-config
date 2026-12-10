vim9script
# autoload/modules/java/template.vim: which template a new Java file gets (class name, package, source set), the
# text of the templates, and when a buffer is filled. The text is inserted plainly here; the fields of a snippet
# need a terminal.

import autoload 'modules/java/template.vim'

def Resolved(path: string): list<any>
    return template.Resolve(template.Context(path))
enddef

def TestRules()
    g:Equal('context', {package: 'com.acme.order', source_set: 'main', class: 'Order'},
        template.Context('/work/shop/src/main/java/com/acme/order/Order.java'))
    g:Equal('default package', {package: '', source_set: 'test', class: 'Smoke'}, template.Context('/work/shop/src/test/java/Smoke.java'))
    g:Equal('the last source root of the path counts', 'integrationTest',
        template.Context('/work/src/main/java/tool/src/integrationTest/java/a/B.java').source_set)
    g:Equal('not a source root', {}, template.Context('/work/shop/scripts/Order.java'))
    g:Equal('package-info has no type', {}, template.Context('/work/shop/src/main/java/com/acme/package-info.java'))
    g:Equal('not a java file', {}, template.Context('/work/shop/src/main/java/com/acme/notes.txt'))

    const main = '/work/shop/src/main/java/com/acme/'
    const test = '/work/shop/src/test/java/com/acme/'
    g:Equal('plain class', ['class', 1], Resolved(main .. 'order/Order.java'))
    g:Equal('test class by name, in a test source set', ['test', 1], Resolved(test .. 'order/OrderTest.java'))
    g:Equal('integration test', ['test', 1], Resolved('/work/shop/src/integrationTest/java/com/acme/OrderIT.java'))
    g:Equal('a *Test class of the production code is not a test', ['class', 1], Resolved(main .. 'order/LoadTest.java'))
    g:Equal('exception by name', ['exception', 1], Resolved(main .. 'order/OrderNotFoundException.java'))
    g:Equal('service by name', ['component', 3], Resolved(main .. 'order/OrderService.java'))
    g:Equal('configuration by name', ['component', 2], Resolved(main .. 'order/KafkaConfig.java'))
    g:Equal('the name wins over the package', ['mapper', 1], Resolved(main .. 'service/OrderMapper.java'))
    g:Equal('service by package', ['component', 3], Resolved(main .. 'service/Orders.java'))
    g:Equal('component by package', ['component', 1], Resolved(main .. 'kafka/listeners/Orders.java'))
    g:Equal('a sub-package of a pattern does not match', ['class', 1], Resolved(main .. 'listeners/internal/Orders.java'))
    g:Equal('the package is matched in any case', ['immutable', 1], Resolved('/w/src/main/java/com/acme/DTO/Order.java'))
    g:Equal('entity', ['mutable', 1], Resolved(main .. 'entity/Order.java'))
    g:Equal('enum by package', ['enum', 1], Resolved(main .. 'status/OrderState.java'))
    g:Equal('interface by package', ['interface', 1], Resolved(main .. 'port/Orders.java'))
    g:Equal('use case', ['usecase', 1], Resolved(main .. 'usecase/PlaceOrder.java'))
    g:Equal('controller by package', ['controller', 1], Resolved(main .. 'rest/Orders.java'))
    g:Equal('properties by name', ['properties', 1], Resolved(main .. 'order/OrderProperties.java'))
    g:Equal('util by name', ['util', 1], Resolved(main .. 'order/OrderUtils.java'))

    g:Equal('completion of the command', ['component', 'controller'], modules#java#template#Complete('co', '', 0))
    g:Check('every template of the rules has a description', template.Names()->index('gateway') >= 0 && len(template.Names()) == 17)
enddef

def TestText()
    const context = {package: 'com.acme.order', source_set: 'main', class: 'Order'}
    g:Equal('class as a snippet', ['package com.acme.order;', '', 'public class Order {', '', "\t$0", '}'], template.Snippet('class', context))
    g:Equal('class as text, the cursor on the empty line', [['package com.acme.order;', '', 'public class Order {', '', '', '}'], 5, 1],
        template.Plain(template.Snippet('class', context)))
    g:Equal('no package line in the default package', 'public class Order {', template.Snippet('class', {package: '', source_set: 'main', class: 'Order'})[0])

    const component = template.Snippet('component', context, 3)
    g:Check('the preferred variant is the first of the list', component->index('${1|@Service,@Component,@Configuration,@Repository|}') > 0)
    g:Check('as text it is the one that stands there', template.Plain(component)[0]->index('@Service') > 0)

    const exception = template.Plain(template.Snippet('exception', {package: 'a', source_set: 'main', class: 'OrderException'}))[0]
    g:Equal('exception: parent', 'public class OrderException extends RuntimeException {', exception[2])
    g:Equal('exception: constructor, indented as the buffer is', '    public OrderException(String message, Throwable cause) {', exception[8])

    const test = template.Plain(template.Snippet('test', {package: 'a', source_set: 'test', class: 'OrderTest'}))
    g:Equal('test: the default of a field', '    void shouldDoSomething() {', test[0][8])
    g:Equal('test: the cursor in the body', [10, 1], [test[1], test[2]])

    g:Equal('immutable, second variant', '@Value(staticConstructor = "of")',
        template.Snippet('immutable', context, 2)[5])
    g:Equal('use case, second variant', 'public class Order extends  {',
        template.Plain(template.Snippet('usecase', context, 2))[0]->filter((_, line) => line =~# '^public class')[0])
    g:Equal('record: a field without a default leaves nothing', 'public record Order() {', template.Plain(template.Snippet('record', context))[0][2])
    g:Equal('repository: defaults', 'public interface Order extends JpaRepository<Entity, Long> {',
        template.Plain(template.Snippet('repository', context))[0]->filter((_, line) => line =~# '^public')[0])
enddef

# Open {path} and give the timer of the template its turn.
def Open(path: string)
    execute 'edit' fnameescape(path)
    sleep 60m
enddef

def TestBuffers()
    g:file_template_plain = true
    const root = getcwd() .. '/shop/src/main/java/com/acme'
    mkdir(root .. '/service', 'p')
    mkdir(getcwd() .. '/shop/scripts', 'p')

    Open(root .. '/service/OrderService.java')
    g:Equal('a new file is filled', [
        'package com.acme.service;',
        '',
        'import lombok.RequiredArgsConstructor;',
        'import lombok.extern.slf4j.Slf4j;',
        'import lombok.AccessLevel;',
        'import lombok.experimental.FieldDefaults;',
        'import org.springframework.stereotype.Component;',
        'import org.springframework.context.annotation.Configuration;',
        'import org.springframework.stereotype.Repository;',
        'import org.springframework.stereotype.Service;',
        '',
        '@Slf4j',
        '@Service',
        '@RequiredArgsConstructor',
        '@FieldDefaults(level = AccessLevel.PRIVATE, makeFinal = true)',
        'public class OrderService {',
        '',
        '',
        '}',
    ], getline(1, '$'))
    g:Equal('the cursor is in the body', 18, line('.'))
    g:Equal('the template is remembered', 'component', b:file_template_applied)
    set nomodified

    # an empty file on disk is a new file too
    writefile([], root .. '/Empty.java')
    Open(root .. '/Empty.java')
    g:Equal('an empty file is filled', 'public class Empty {', getline(3))
    set nomodified

    # nothing that has text is touched
    writefile(['// mine'], root .. '/Written.java')
    Open(root .. '/Written.java')
    g:Equal('a file with text is left alone', ['// mine'], getline(1, '$'))
    Open(root .. '/package-info.java')
    g:Equal('package-info is left alone', [''], getline(1, '$'))
    Open(getcwd() .. '/shop/scripts/Tool.java')
    g:Equal('a file outside a source root is left alone', [''], getline(1, '$'))

    g:file_template_enabled = false
    Open(root .. '/Off.java')
    g:Equal('switched off', [''], getline(1, '$'))
    g:file_template_enabled = true

    # :FileTemplate
    execute 'FileTemplate record'
    g:Equal(':FileTemplate fills the empty buffer', ['package com.acme;', '', 'public record Off() {', '', '', '}'], getline(1, '$'))
    execute 'FileTemplate enum'
    g:Equal('not a second time: the buffer has text', 'public record Off() {', getline(3))
    g:Check('it says why', g:utils#notify#History()->join("\n") =~# 'The buffer is not empty')
    silent :%delete _
    execute 'FileTemplate immutable 2'
    g:Equal(':FileTemplate with a variant', '@Value(staticConstructor = "of")', getline(6))
    silent :%delete _
    execute 'FileTemplate nothing'
    g:Check('an unknown template is named', g:utils#notify#History()->join("\n") =~# 'No file template "nothing"')
    enew!
enddef

def Test()
    TestRules()
    TestText()
    TestBuffers()
enddef

g:RunTest(Test)