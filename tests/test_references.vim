vim9script
# autoload/modules/java/references.vim: what a line of a generated mapper writes, the @Mapping lines behind it,
# the accessors of a property. With jdtls and MapStruct in the local Maven repository: `gr` on a field of a model,
# and `gd` on the parts of the paths of that mapper (autoload/modules/java/mapstruct.vim).

import autoload 'modules/java/references.vim'
import autoload 'modules/java/jdtls.vim'
import autoload 'modules/java/mapstruct.vim'
# The LSP plugin comes with the first file of a language (plugins/lsp.vim): here it is imported before that.
plug#load('lsp')
import autoload 'lsp/lsp.vim'

# What MapStruct 1.6.3 generates for the mapper below.
const impl = [
    'package demo.mapper;',                                                          # 1
    '',
    'import demo.dto.PersonDto;',
    'import javax.annotation.processing.Generated;',
    '',                                                                              # 5
    '@Generated(',
    '    value = "org.mapstruct.ap.MappingProcessor"',
    ')',
    'public class PersonMapperImpl implements PersonMapper {',
    '',                                                                              # 10
    '    @Override',
    '    public PersonDto toDto(Person person) {',
    '        if ( person == null ) {',
    '            return null;',
    '        }',                                                                     # 15
    '',
    '        PersonDto personDto = new PersonDto();',
    '',
    '        personDto.setInner( addressToInner( person.getAddress() ) );',
    '        personDto.setFullName( person.getName() );',                            # 20
    '        personDto.setCityName( personAddressCity( person ) );',
    '        personDto.setState( toState( person.getStatus() ) );',
    '        if ( person.isActive() ) {',
    '            personDto.setLabel( person.getName() + "!" );',
    '        }',                                                                     # 25
    '',
    '        return personDto;',
    '    }',
    '',
    '    @Override',                                                                 # 30
    '    public Person toPerson(PersonDto dto, String note) {',
    '        Person person = new Person();',
    '',
    '        person.setName( dto.getFullName() );',
    '        person.iban = dto.getIban();',                                          # 35
    '',
    '        return person;',
    '    }',
    '',
    '    @Override',                                                                 # 40
    '    public State toState(Status status) {',
    '        State state;',
    '',
    '        switch ( status ) {',
    '            case NEW: state = State.PENDING;',                                  # 45
    '            break;',
    '            default: throw new IllegalArgumentException( "Unexpected enum constant: " + status );',
    '        }',
    '',
    '        return state;',                                                         # 50
    '    }',
    '',
    '    protected PersonDto.Inner addressToInner(Address address) {',
    '        PersonDto.Inner inner = new PersonDto.Inner();',
    '',                                                                              # 55
    '        inner.setStreet( address.getStreet() );',
    '',
    '        return inner;',
    '    }',
    '',                                                                              # 60
    '    private String personAddressCity(Person person) {',
    '        Address address = person.getAddress();',
    '        if ( address == null ) {',
    '            return null;',
    '        }',                                                                     # 65
    '        return address.getCity();',
    '    }',
    '}',
]

const mapper = [
    'package demo.mapper;',                                                          # 1
    '',
    '@Mapper',
    'public interface PersonMapper {',
    '',                                                                              # 5
    '    @Mapping(target = "fullName", source = "name")',
    '    @Mapping(target = "cityName", source = "address.city")',
    '    @Mapping(target = "inner.street", source = "address.street")',
    '    @Mapping(target = "state", source = "status")',
    '    @Mapping(',                                                                 # 10
    '        target = "label",',
    '        conditionExpression = "java(person.isActive())",',
    '        source = "name"',
    '    )',
    '    PersonDto toDto(Person person);',                                           # 15
    '',
    '    @Mapping(target = "name", source = "dto.fullName")',
    '    @Mapping(target = "iban", source = "iban")',
    '    Person toPerson(PersonDto dto, String note);',
    '',                                                                              # 20
    '    // an overload: other parameters, the same target',
    '    @Mapping(target = "name", constant = "x")',
    '    Person toPerson(PersonDto dto);',
    '',
    '    @ValueMapping(source = "NEW", target = "PENDING")',                         # 25
    '    @ValueMapping(source = "ACTIVE", target = "ENABLED")',
    '    State toState(Status status);',
    '}',
]

const person = [
    'package demo.model;',                                                           # 1
    '',
    'public class Person',
    '        extends Base {',
    '',                                                                              # 5
    '    private String name;',
    '    @Nullable private Address address;',
    '    public String iban;',
    '',
    '    public String getName() {',                                                 # 10
    '        String name = this.name;',
    '        return name;',
    '    }',
    '',
    '    public void setName(String name) {',                                        # 15
    '        this.name = name;',
    '    }',
    '',
    '    public Address getAddress() {',
    '        return address;',                                                       # 20
    '    }',
    '',
    '    public static class Inner {',
    '',
    '        private String name;',                                                  # 25
    '',
    '        public String getName() {',
    '            return name;',
    '        }',
    '    }',                                                                         # 30
    '',
    '    public boolean isName() {',
    '        return name != null;',
    '    }',
    '}',                                                                             # 35
    '',
    'record Point(int x, String name) {',
    '',
    '    String name() {',
    '        return name;',                                                          # 40
    '    }',
    '}',
]

# The byte index of {text} in line {lnum} of {lines}, {offset} bytes into it.
def At(lines: list<string>, lnum: number, text: string, offset: number = 0): number
    return stridx(lines[lnum - 1], text) + offset
enddef

def SinksAt(lnum: number, text: string, offset: number = 0): list<dict<any>>
    return references.Sinks(impl, lnum, At(impl, lnum, text, offset))[0]
enddef

def TestSinks()
    g:Equal('a getter that is read: the property the statement writes, the source side',
        [{method: 'toDto', params: 1, sink: 'fullName', side: 'source'}], SinksAt(20, 'getName'))
    g:Equal('the setter itself: the target side',
        [{method: 'toDto', params: 1, sink: 'fullName', side: 'target'}], SinksAt(20, 'setFullName'))
    g:Equal('two parameters are counted',
        [{method: 'toPerson', params: 2, sink: 'name', side: 'target'}], SinksAt(34, 'setName'))
    g:Equal('a field that is assigned', [{method: 'toPerson', params: 2, sink: 'iban', side: 'source'}], SinksAt(35, 'getIban'))
    g:Equal('a helper of a nested source: the statement that calls it',
        [{method: 'toDto', params: 1, sink: 'cityName', side: ''}], SinksAt(66, 'getCity'))
    g:Equal('any line of the helper', [{method: 'toDto', params: 1, sink: 'cityName', side: ''}], SinksAt(62, 'getAddress'))
    g:Equal('a helper of a nested target: the property it writes itself',
        [{method: 'toDto', params: 1, sink: 'street', side: 'source'}], SinksAt(56, 'getStreet'))
    g:Equal('the setter in that helper', [{method: 'toDto', params: 1, sink: 'street', side: 'target'}], SinksAt(56, 'setStreet'))
    g:Equal('the argument of a helper call', [{method: 'toDto', params: 1, sink: 'inner', side: 'source'}], SinksAt(19, 'getAddress'))
    g:Equal('an enum constant of a switch: the source', [{method: 'toState', params: 1, value: 'NEW', side: ''}], SinksAt(45, 'NEW'))
    g:Equal('the target constant', [{method: 'toState', params: 1, value: 'PENDING', side: ''}], SinksAt(45, 'PENDING'))
    g:Equal('in a condition nothing is written: the method alone', [{method: 'toDto', params: 1, side: ''}], SinksAt(23, 'isActive'))
    g:Equal('outside a method', [], SinksAt(9, 'PersonMapper {'))
    g:Equal('not truncated', false, references.Sinks(impl, 66, At(impl, 66, 'getCity'))[1])

    # helpers that call helpers: the innermost property stays; a chain that is too long is given up, and said so
    var chain = ['public class DeepMapperImpl implements DeepMapper {', '', '    @Override', '    public A toA(B b) {', '        a.setX( h1( b ) );', '    }']
    for level in range(1, 10)
        chain->extend(['', $'    private C h{level}(B b) ' .. '{', level < 10 ? $'        return h{level + 1}( b );' : '        return b.getDeep();', '    }'])
    endfor
    const deep_line = chain->index('        return b.getDeep();') + 1
    g:Equal('ten helpers deep: nothing', [[], true], references.Sinks(chain, deep_line, 17))
    const third = chain->index('        return h4( b );') + 1
    g:Equal('three helpers deep', [[{method: 'toA', params: 1, sink: 'x', side: ''}], false], references.Sinks(chain, third, 15))
    const loop = ['class LoopImpl implements Loop {', '    private A a(B b) {', '        return b( b.getX() );', '    }', '', '    private A b(B b) {',
        '        return a( b );', '    }', '}']
    g:Equal('helpers that call each other end', [[], false], references.Sinks(loop, 3, 20))
enddef

def Lines(descriptions: list<dict<any>>, names: list<string>): list<number>
    return references.MappingsFor(mapper, descriptions, names)->mapnew((_, item) => item.lnum)
enddef

def Marked(description: dict<any>, names: list<string>): string
    const items = references.MappingsFor(mapper, [description], names)
    return empty(items) ? '' : $'{items[0].lnum}:{strpart(mapper[items[0].lnum - 1], 0, items[0].col)->matchstr("\\w\\+\\ze\\s*=\\s*\"[^\"]*$")}:{strpart(mapper[items[0].lnum - 1], items[0].col, items[0].end_col - items[0].col)}'
enddef

def TestMappings()
    const name = references.SiblingNames('name')
    g:Equal('the names of a property', ['getName', 'isName', 'name', 'setName'], name)
    g:Equal('from its getter', name, references.SiblingNames('getName'))
    g:Equal('from its setter', name, references.SiblingNames('setName'))
    g:Equal('a getter of a boolean', ['active', 'getActive', 'isActive', 'setActive'], references.SiblingNames('isActive'))
    g:Equal('a word that only begins like an accessor', ['getIssuer', 'isIssuer', 'issuer', 'setIssuer'], references.SiblingNames('issuer'))

    g:Equal('the line whose target is the property, marked where the name is read',
        '6:source:name', Marked({method: 'toDto', params: 1, sink: 'fullName', side: 'source'}, name))
    g:Equal('marked at the target when the name is not in the line',
        '6:target:fullName', Marked({method: 'toDto', params: 1, sink: 'fullName', side: 'source'}, ['other']))
    g:Equal('only the method of that name and number of parameters',
        [17], Lines([{method: 'toPerson', params: 2, sink: 'name', side: 'target'}], name))
    g:Equal('the overload', [22], Lines([{method: 'toPerson', params: 1, sink: 'name', side: 'target'}], name))
    g:Equal('a path with the name of a parameter', '17:target:name', Marked({method: 'toPerson', params: 2, sink: 'name', side: 'target'}, name))
    const iban = references.SiblingNames('iban')
    g:Equal('the same name on both sides: the side that was read',
        '18:source:iban', Marked({method: 'toPerson', params: 2, sink: 'iban', side: 'source'}, iban))
    g:Equal('the side that was written', '18:target:iban', Marked({method: 'toPerson', params: 2, sink: 'iban', side: 'target'}, iban))
    g:Equal('a nested target: its last part', '8:source:street',
        Marked({method: 'toDto', params: 1, sink: 'street', side: 'source'}, references.SiblingNames('street')))
    g:Equal('a nested target: its first part', '8:target:inner',
        Marked({method: 'toDto', params: 1, sink: 'inner', side: 'target'}, references.SiblingNames('inner')))
    g:Equal('a part of a source path', '7:source:address',
        Marked({method: 'toDto', params: 1, sink: 'cityName', side: ''}, references.SiblingNames('getAddress')))
    g:Equal('an annotation over several lines: the line with the name', '13:source:name',
        Marked({method: 'toDto', params: 1, sink: 'label', side: 'source'}, name))
    g:Equal('a use in a condition: the expression that names it', '12:conditionExpression:isActive',
        Marked({method: 'toDto', params: 1, side: ''}, references.SiblingNames('active')))
    g:Equal('no expression names it: nothing', [], Lines([{method: 'toDto', params: 1, side: ''}], name))
    g:Equal('an enum constant: its value mapping', '25:source:NEW', Marked({method: 'toState', params: 1, value: 'NEW', side: ''}, ['NEW']))
    g:Equal('the constant of the other enum', '25:target:PENDING', Marked({method: 'toState', params: 1, value: 'PENDING', side: ''}, ['PENDING']))
    g:Equal('a constant that is not mapped', [], Lines([{method: 'toState', params: 1, value: 'OTHER', side: ''}], ['OTHER']))
    g:Equal('each line once, in the order of the descriptions', [7, 6],
        Lines([{method: 'toDto', params: 1, sink: 'cityName', side: ''}, {method: 'toDto', params: 1, sink: 'fullName', side: ''},
            {method: 'toDto', params: 1, sink: 'cityName', side: 'source'}], name))
    g:Equal('a method the mapper does not have', [], Lines([{method: 'other', params: 1, sink: 'name', side: ''}], name))

    # a mapper that is an abstract class, annotations in a container
    const abstract = [
        '@Mapper',
        'public abstract class DocMapper {',
        '',
        '    @Mappings({',
        '        @Mapping(target = "name", source = "title"),',
        '        @Mapping(target = "othr.schmeNm.prtry", source = "scheme")',
        '    })',
        '    protected abstract Doc toDoc(Source source);',
        '}',
    ]
    g:Equal('an abstract class, @Mappings: the first', [5],
        references.MappingsFor(abstract, [{method: 'toDoc', params: 1, sink: 'name', side: 'target'}], name)->mapnew((_, item) => item.lnum))
    g:Equal('a part in the middle of a nested target', [6],
        references.MappingsFor(abstract, [{method: 'toDoc', params: 1, sink: 'schmeNm', side: 'target'}], ['schmeNm'])->mapnew((_, item) => item.lnum))
enddef

def TestSiblings()
    const names = references.SiblingNames('name')
    const own = [[6, 19], [10, 18], [15, 16], [32, 19]]
    g:Equal('from the field: the field and its accessors', own, references.SiblingPositions(person, 6, names))
    g:Equal('from a line of a method of the class', own, references.SiblingPositions(person, 12, names))
    g:Equal('a nested class has members of its own', [[25, 23], [27, 22]], references.SiblingPositions(person, 28, names))
    g:Equal('a member after an annotation', [[7, 30], [19, 19]], references.SiblingPositions(person, 7, references.SiblingNames('address')))
    g:Equal('a record: the component and the accessor', [[37, 27], [39, 11]], references.SiblingPositions(person, 40, names))
    g:Equal('outside a class', [], references.SiblingPositions(person, 1, names))
    g:Equal('no member of that name', [], references.SiblingPositions(person, 6, ['other']))
enddef

# --- with jdtls: a Maven project whose mapper MapStruct generates inside jdtls ---------------------------------

def WriteProject()
    for dir in ['model', 'dto', 'mapper']
        mkdir('src/main/java/demo/' .. dir, 'p')
    endfor
    mkdir('src/test/java/demo', 'p')
    mkdir('.git')
    writefile([
        '<?xml version="1.0" encoding="UTF-8"?>',
        '<project xmlns="http://maven.apache.org/POM/4.0.0">',
        '    <modelVersion>4.0.0</modelVersion>',
        '    <groupId>demo</groupId>',
        '    <artifactId>demo</artifactId>',
        '    <version>1.0</version>',
        '    <properties>',
        '        <maven.compiler.source>21</maven.compiler.source>',
        '        <maven.compiler.target>21</maven.compiler.target>',
        '        <project.build.sourceEncoding>UTF-8</project.build.sourceEncoding>',
        '    </properties>',
        '    <dependencies>',
        '        <dependency>',
        '            <groupId>org.mapstruct</groupId>',
        '            <artifactId>mapstruct</artifactId>',
        '            <version>1.6.3</version>',
        '        </dependency>',
        '    </dependencies>',
        '    <build>',
        '        <plugins>',
        '            <plugin>',
        '                <groupId>org.apache.maven.plugins</groupId>',
        '                <artifactId>maven-compiler-plugin</artifactId>',
        '                <configuration>',
        '                    <annotationProcessorPaths>',
        '                        <path>',
        '                            <groupId>org.mapstruct</groupId>',
        '                            <artifactId>mapstruct-processor</artifactId>',
        '                            <version>1.6.3</version>',
        '                        </path>',
        '                    </annotationProcessorPaths>',
        '                </configuration>',
        '            </plugin>',
        '        </plugins>',
        '    </build>',
        '</project>',
    ], 'pom.xml')
    writefile([
        'package demo.model;',
        '',
        'public class Address {',
        '',
        '    private String city;',                                  # 5
        '',
        '    public String getCity() {',                             # 7
        '        return city;',
        '    }',
        '',
        '    public void setCity(String city) {',
        '        this.city = city;',
        '    }',
        '}',
    ], 'src/main/java/demo/model/Address.java')
    writefile(['package demo.model;', '', 'public enum Status {', '    NEW,', '    ACTIVE', '}'], 'src/main/java/demo/model/Status.java')
    writefile(['package demo.dto;', '', 'public enum State {', '    PENDING,', '    ENABLED', '}'], 'src/main/java/demo/dto/State.java')
    writefile([
        'package demo.model;',
        '',
        'public class Person {',
        '',
        '    private String name;',                                  # 5
        '    private Address address;',
        '    private Status status;',
        '',
        '    public String getName() {',
        '        return name;',
        '    }',
        '',
        '    public void setName(String name) {',
        '        this.name = name;',
        '    }',
        '',
        '    public Address getAddress() {',
        '        return address;',
        '    }',
        '',
        '    public void setAddress(Address address) {',
        '        this.address = address;',
        '    }',
        '',
        '    public Status getStatus() {',
        '        return status;',
        '    }',
        '',
        '    public void setStatus(Status status) {',
        '        this.status = status;',
        '    }',
        '}',
    ], 'src/main/java/demo/model/Person.java')
    writefile([
        'package demo.dto;',
        '',
        'public class PersonDto {',
        '',
        '    private String fullName;',
        '    private String cityName;',
        '    private State state;',
        '    private Inner inner;',
        '',
        '    public String getFullName() {',
        '        return fullName;',
        '    }',
        '',
        '    public void setFullName(String fullName) {',
        '        this.fullName = fullName;',
        '    }',
        '',
        '    public String getCityName() {',
        '        return cityName;',
        '    }',
        '',
        '    public void setCityName(String cityName) {',
        '        this.cityName = cityName;',
        '    }',
        '',
        '    public State getState() {',
        '        return state;',
        '    }',
        '',
        '    public void setState(State state) {',
        '        this.state = state;',
        '    }',
        '',
        '    public Inner getInner() {',
        '        return inner;',
        '    }',
        '',
        '    public void setInner(Inner inner) {',
        '        this.inner = inner;',
        '    }',
        '',
        '    public static class Inner {',
        '',
        '        private String city;',                              # 44
        '',
        '        public String getCity() {',
        '            return city;',
        '        }',
        '',
        '        public void setCity(String city) {',                # 50
        '            this.city = city;',
        '        }',
        '    }',
        '}',
    ], 'src/main/java/demo/dto/PersonDto.java')
    writefile([
        'package demo.mapper;',
        '',
        'import demo.dto.PersonDto;',
        'import demo.dto.State;',
        'import demo.model.Person;',
        'import demo.model.Status;',
        'import org.mapstruct.Mapper;',
        'import org.mapstruct.Mapping;',
        'import org.mapstruct.ValueMapping;',
        '',
        '@Mapper',
        'public interface PersonMapper {',
        '',
        '    @Mapping(target = "fullName", source = "person.name")',           # 14
        '    @Mapping(target = "cityName", source = "address.city")',          # 15
        '    @Mapping(target = "inner.city", source = "address.city")',        # 16
        '    @Mapping(target = "state", source = "status")',
        '    PersonDto toDto(Person person);',                                 # 18
        '',
        '    @Mapping(target = "name", source = "fullName")',                  # 20
        '    @Mapping(target = "address", ignore = true)',
        '    @Mapping(target = "status", ignore = true)',
        '    Person toPerson(PersonDto dto);',
        '',
        '    @ValueMapping(source = "NEW", target = "PENDING")',               # 25
        '    @ValueMapping(source = "ACTIVE", target = "ENABLED")',
        '    State toState(Status status);',
        '}',
    ], 'src/main/java/demo/mapper/PersonMapper.java')
    writefile([
        'package demo;',
        '',
        'import demo.model.Person;',
        '',
        'class PersonTest {',
        '',
        '    void names() {',
        '        new Person().setName("x");',
        '    }',
        '}',
    ], 'src/test/java/demo/PersonTest.java')
enddef

# the server of the project: the window of a result (the quickfix list) has none
var jdtls_server: dict<any> = {}

def Popup(): number
    return jdtls_server.peekSymbolPopup
enddef

def ClosePopups()
    for id in [jdtls_server.peekSymbolPopup, jdtls_server.peekSymbolFilePopup]
        if winbufnr(id) != -1
            popup_close(id, -1)
        endif
    endfor
enddef

# `gr` at {text} of line {lnum}: the lines of the list, [] when no list came. {scope}: as for References().
def Listed(lnum: number, text: string, scope: string = ''): list<string>
    ClosePopups()
    cclose
    setqflist([], 'r')
    const notes = len(g:utils#notify#History())
    cursor(lnum, stridx(getline(lnum), text) + 1)
    references.References(scope)
    # a result, or a note that there is none
    g:WaitFor(() => winbufnr(Popup()) != -1 || !empty(getqflist())
        || g:utils#notify#History()[notes :]->join("\n") =~# 'References\|references\|scope', 60000)
    return winbufnr(Popup()) != -1 ? getbufline(winbufnr(Popup()), 1, '$') : []
enddef

def Symbols(query: string): number
    const reply = jdtls_server.rpc('workspace/symbol', {query: query})
    return len(get(reply, 'result', []))
enddef

def TestWithJdtls()
    const repository = expand('~/.m2/repository/org/mapstruct')
    if !executable('jdtls') || !filereadable(repository .. '/mapstruct-processor/1.6.3/mapstruct-processor-1.6.3.jar')
            || !filereadable(repository .. '/mapstruct/1.6.3/mapstruct-1.6.3.jar')
        return
    endif
    WriteProject()
    g:LspEnable()
    edit src/main/java/demo/model/Person.java
    const generated = 'target/generated-sources/annotations/demo/mapper/PersonMapperImpl.java'
    g:Check('jdtls gets ready', g:WaitFor(() => g:LspServerReady(), 90000))
    jdtls_server = lsp#buffer#CurbufGetServerByName('jdtls')
    if empty(jdtls_server)
        return
    endif
    g:Check('MapStruct runs inside jdtls', g:WaitFor(() => filereadable(generated), 150000))

    # the index follows the build: asked until the generated mapper is among the references
    var lines: list<string> = []
    for attempt in range(20)
        lines = Listed(5, 'name;')
        if lines->join("\n") =~# '@Mapping'
            break
        endif
        sleep 2
    endfor
    g:Check('gr on a field: the mapping that reads it comes first', get(lines, 0, '') =~# '@Mapping(target = "fullName", source = "person\.name")')
    g:Check('then the mapping that writes it', get(lines, 1, '') =~# '@Mapping(target = "name", source = "fullName")')
    g:Equal('only these two: no other mapping has a name of that kind', 2, lines->copy()->filter((_, line) => line =~# '@Mapping')->len())
    g:Check('the calls MapStruct generated are references too', lines->join("\n") =~# 'personDto\.setFullName( person\.getName() )')
    g:Check('the reference of a test is the last one', get(lines, -1, '') =~# 'new Person()\.setName("x")')
    g:Check('the place the search began at is left out', lines->copy()->filter((_, line) => line =~# 'private String name;')->empty())
    g:Equal('the title counts the mappings', 'References (2 in mappers)', popup_getoptions(Popup()).title->trim())
    g:Check('the search scope of jdtls is back: classes of libraries are found', Symbols('ArrayList') > 0)

    lines = Listed(9, 'getName')
    g:Check('from the getter: the same two mappings', get(lines, 0, '') =~# 'source = "person\.name"' && get(lines, 1, '') =~# 'target = "name"')
    lines = Listed(13, 'setName', 'main')
    g:Check('gM: the mappings and the production code', get(lines, 0, '') =~# '@Mapping' && lines->join("\n") =~# 'person\.setName( dto\.getFullName() )')
    g:Check('gM: without the tests', lines->join("\n") !~# 'new Person()')
    g:Equal('the title names that scope', 'References (2 in mappers) [main]', popup_getoptions(Popup()).title->trim())

    edit src/main/java/demo/model/Address.java
    lines = Listed(5, 'city;')
    g:Equal('a part of a nested source: both lines that read it', [true, true],
        [get(lines, 0, '') =~# 'target = "cityName", source = "address\.city"', get(lines, 1, '') =~# 'target = "inner\.city", source = "address\.city"'])
    g:Equal('and no line of another property', 2, lines->copy()->filter((_, line) => line =~# '@Mapping')->len())

    edit src/main/java/demo/dto/PersonDto.java
    lines = Listed(44, 'city;')
    g:Check('a nested target: the line that writes it', get(lines, 0, '') =~# 'target = "inner\.city"')
    g:Equal('not the line that only reads a city', 1, lines->copy()->filter((_, line) => line =~# '@Mapping')->len())

    edit src/main/java/demo/model/Status.java
    lines = Listed(4, 'NEW')
    g:Check('an enum constant: its value mapping', get(lines, 0, '') =~# '@ValueMapping(source = "NEW", target = "PENDING")')
    g:Equal('one value mapping', 1, lines->copy()->filter((_, line) => line =~# '@ValueMapping')->len())

    # a type: no mappings; the libraries are searched only when asked for
    edit src/main/java/demo/mapper/PersonMapper.java
    lines = Listed(25, 'ValueMapping')
    g:Check('gr on a type: its uses in the project, in the list of gr', len(lines) >= 2 && lines->join("\n") =~# 'import org\.mapstruct\.ValueMapping;')
    g:Equal('no class of a library among them: no quickfix list', [], getqflist())
    Listed(25, 'ValueMapping', 'all')
    const everywhere = getqflist()->mapnew((_, item) => bufname(item.bufnr))
    g:Check('gR: with the libraries, in the quickfix list', everywhere->copy()->filter((_, name) => name =~# '^jdt://')->len() > 0)
    g:Check('the uses in the project are there too', everywhere->copy()->filter((_, name) => name =~# 'PersonMapper\.java$')->len() > 0)
    g:Equal('the title names the scope', 'References [all]: ValueMapping', getqflist({title: 1}).title)
    cclose
    g:Equal('an unknown scope is refused', [], Listed(25, 'ValueMapping', 'everything'))
    g:Check('it says so', g:utils#notify#History()->join("\n") =~# 'Unknown search scope everything')
    lines = Listed(12, 'PersonMapper')
    g:Check('a search after one with the libraries is in the project again', !empty(lines) && empty(getqflist()))
    ClosePopups()

    # --- gd on a part of a path: classes of the project, a nested class, enums (needs the helper server)
    if !filereadable(expand('~/tools/java-extensions/mapstruct/mapstruct-path-explorer-repo/target/mapstruct-path-explorer.jar'))
        return
    endif
    g:Equal('a part of a source path: the getter of the class the path leads to', ['Address.java', 7], Landed(15, 'city")'))
    g:Equal('the first part of a source path: the getter of the type of the parameter', ['Person.java', 17], Landed(15, 'address.'))
    g:Equal('a target in a nested class: its setter, not one of the outer class', ['PersonDto.java', 50], Landed(16, 'city", source'))
    g:Equal('the first part of that target', ['PersonDto.java', 38], Landed(16, 'inner.'))
    g:Equal('a plain target', ['PersonDto.java', 14], Landed(14, 'fullName'))
    g:Equal('the name of a parameter: the parameter', ['PersonMapper.java', 18], Landed(14, 'person.'))
    g:Equal('a value mapping, source: the constant', ['Status.java', 4], Landed(25, 'NEW'))
    g:Equal('a value mapping, target: the constant of the other enum', ['State.java', 4], Landed(25, 'PENDING'))
    g:Equal('outside a path gd is the one of jdtls', ['Person.java', 3], Landed(18, 'Person person'))
    mapstruct.Stop()
enddef

# `gd` at {text} of line {lnum} of the mapper: [file, line] the cursor lands on.
def Landed(lnum: number, text: string): list<any>
    edit src/main/java/demo/mapper/PersonMapper.java
    cursor(lnum, stridx(getline(lnum), text) + 1)
    jdtls.Goto('definition')
    g:WaitFor(() => expand('%:t') !=# 'PersonMapper.java' || line('.') != lnum, 30000)
    return [expand('%:t'), line('.')]
enddef

def Test()
    TestSinks()
    TestMappings()
    TestSiblings()
    TestWithJdtls()
enddef

g:RunTest(Test)