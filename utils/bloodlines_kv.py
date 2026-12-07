"""Read the original KeyValues weapon/vendor definitions, preserving blocks."""
import re


def parse(source):
    tokens=[]
    for match in re.finditer(r'//[^\r\n]*|"(?:\\.|[^"\\])*"|[{}]|[^\s{}"]+',source):
        value=match[0]
        if value.startswith('//'):continue
        if value.startswith('"'):
            value=value[1:-1].replace(r'\"','"').replace('\\\\','\\')
        tokens.append(value)
    at=0
    def block(nested=False):
        nonlocal at
        result=[]
        while at<len(tokens):
            key=tokens[at];at+=1
            if key=='}':
                if not nested:raise ValueError('Unexpected closing KV block')
                return result
            if at>=len(tokens):raise ValueError('Missing KV value: '+key)
            value=tokens[at];at+=1
            result.append((key,block(True) if value=='{' else value))
        if nested:raise ValueError('Unclosed KV block')
        return result
    return block()


def values(node):return {k.lower():v for k,v in node if isinstance(v,str)}
def blocks(node,name):return [v for k,v in node if k.lower()==name.lower() and isinstance(v,list)]
