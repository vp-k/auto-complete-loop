"""Count candidate writing habits per 10,000 Hangul characters in each input file.

Development aid for docs/benchmarks/humanizer-im-not-ai.md. It only reports numbers.
No hook or gate runs it, and it never blocks anything.

Usage: python -I docs/benchmarks/count-writing-tells.py FILE [FILE ...]
"""
import re, sys
P = {
  'neg-contrast 아니라/넘어': r'(?:것이|게|것은)\s*아니라|단순(?:히|한)[^.\n]{0,25}넘어|뿐만\s*아니라',
  'wrap-up 결론적으로/즉/이를 통해': r'결론적으로|요약하면|정리하면|정리하자면|이를 통해|즉,',
  'cleft 핵심은/중요한 것은': r'핵심은|중요한 것은|관건은|요점은',
  'announce 다음과 같/살펴보': r'다음과 같(?:습니다|다|이)|살펴보(?:겠|자)|크게 (?:두|세|네) 가지',
  'closer 때입니다/이유다': r'때입니다|시점입니다|하는 이유(?:다|입니다)',
  'office 수행/진행/실시': r'수행(?:함|했|하였|합니다|한다)|진행(?:함|했|하였|합니다)|실시(?:함|했|하였|합니다)',
  'transl 에 대해/에 있어/에 의해': r'에 대해|에 대한|에 있어|에 의해|가지고 있|되어지|를 통해|을 통해',
  'inflate 매우 중요/핵심적': r'매우 중요|주목할 만|획기적|크게 기여|핵심적|중요한 역할|완벽(?:한|하게)',
  'dash —': r'\s—\s|—',
  'arrow →': r'→',
  'middot ·': r'·',
  'bold **': r'\*\*[^*\n]+\*\*',
  'emoji': '[\U0001F300-\U0001FAFF✅❌⚠⭐]',
  'chatbot tail': r'도움이 되|필요하시면|말씀해 주|좋은 질문|궁금한 점|원하시면|알려 주세요',
  'comma after connective': r'(?:하고|하며|지만|면서|해서|되고|되며),\s',
  'paren sentence': r'\([^()\n]{8,}(?:다|요|음|함)[.)]',
  'hedge stack': r'수도 있을 것|것으로 보입니다|것으로 보인다|일 수 있습니다',
  'formal noun 점': r'(?:라는|다는|하는) 점',
  'ending 것이다': r'(?:는|다는|라는) 것(?:이다|입니다)|라는 뜻',
}
def sentences(t):
    t = re.sub(r'```.*?```', ' ', t, flags=re.S)
    t = re.sub(r'`[^`]*`', 'X', t)
    lines = [l for l in t.splitlines() if l.strip() and not l.lstrip().startswith('|')]
    return [s.strip() for s in re.split(r'(?<=[.?!다요])\s+|\n', '\n'.join(lines)) if re.search('[가-힣]', s)]
print(f"{'pattern':34s}" + ''.join(f'{a[:14]:>15s}' for a in sys.argv[1:]))
rows = {}
sizes = []
for path in sys.argv[1:]:
    t = open(path, encoding='utf-8').read()
    hangul = len(re.findall('[가-힣]', t)) or 1
    sizes.append(hangul)
    for name, pat in P.items():
        rows.setdefault(name, []).append(len(re.findall(pat, t)) * 10000 / hangul)
    ss = sentences(t)
    rows.setdefault('sentences >60 chars %', []).append(100 * sum(len(s) > 60 for s in ss) / max(1, len(ss)))
for name, vals in rows.items():
    print(f'{name:34s}' + ''.join(f'{v:15.1f}' for v in vals))
print(f"{'hangul chars':34s}" + ''.join(f'{v:15d}' for v in sizes))
