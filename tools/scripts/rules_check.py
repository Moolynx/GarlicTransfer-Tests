"""Says where the app does not keep to its design rules: words, colours, corners and questions."""
import re, glob, sys
words = ['Coming back', 'Came back', 'came back', 'on its way', 'On its way', 'for good', 'Getting it ready', 'Getting your saves', 'Look Again', 'Look There', 'Look at My', 'ready to go', 'Get Saves from', 'Get from PS5',
         'Send to', 'Sent to', 'Who is it for', 'Who are the', 'the Community', 'Resign', 'Finish"', 'right now', 'Have a look']
bad = 0
def say(f, i, what, line):
    global bad
    bad += 1
    print(f'{f}:{i}: {what}: {line.strip()[:110]}')
for f in sorted(glob.glob('App/**/*.swift', recursive=True)):
    for i, line in enumerate(open(f, encoding='utf-8'), 1):
        if line.strip().startswith('//'): continue
        if not f.endswith('Rules.swift'):
            if re.search(r'Color\.(orange|red|green)\b|\(\.(orange|red|green)\)', line): say(f, i, 'colour', line)
            if re.search(r'cornerRadius: ?\d', line) and 'UIBezierPath' not in line: say(f, i, 'corner', line)
            if re.search(r'(PillButton|RedButton)\(.*height: ?\d', line): say(f, i, 'button', line)
            if '.alert(' in line: say(f, i, 'question', line)
        for text in re.findall(r'"((?:[^"\\]|\\.)*)"', line):
            for word in words:
                if word in text and '[PS5]' not in text: say(f, i, word, line)
print('rules:', 'all kept' if not bad else f'{bad} to look at'); sys.exit(bad > 0)
