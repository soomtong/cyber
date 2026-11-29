use random

nouns := []str{'World', '世界', 'दुनिया', 'mundo'}
nouns += random.float().fmt()
for nouns |n|:
    print('Hello, %{n}!')
