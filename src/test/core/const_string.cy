use test

-- A string constant reads escapes as a runtime string does, also in a multi-line literal.
const Tab = 'a\tb'
const Lines = """one
two \"q\""""
const Single = '''x\ny'''
test.eq(3, Tab.len())
test.eq('a\tb', Tab)
test.eq('one\ntwo "q"', Lines)
test.eq('x\ny', Single)
test.eq(3, Single.len())

--cytest: pass
