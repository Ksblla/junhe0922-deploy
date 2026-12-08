import logging


logger = logging.getLogger(__name__)


class Model:
	def __init__(self, opts: dict = {}) -> None:
		'''
		Init model
		'''
		pass

	@staticmethod
	def info() -> dict:
		'''
		Return model info
		'''
		raise NotImplementedError()

	def chat(self, messages: list[dict], args: dict = {}) -> dict:
		'''
		Chat completion
		Creates a model response for the given chat conversation.

		Args:
			messages:
			```
			[{
				"role": "system":
				"content": "You are a helpful assistant."
			},{
				"role": "user",
				"content": "Hello!"
			}]
			```
			args:
			```
			{
				"temperature": 0.8,
				"max_tokens": 4096
			}
			```

		Return:
			completion:
			```
			{
				"model": "gpt-3.5-turbo",
				"message": {
					"role": "assistant",
					"content": "\n\nHello there, how may I assist you today?"
				}
				"usage": {
					"completion_tokens": 9,
					"prompt_tokens": 12,
					"total_tokens": 21,
				}
			}
			```
		'''
		raise NotImplementedError()

	def invoke(self, content: str, args: dict = {}) -> str:
		'''
		Simple Chat
		'''
		messages = [{
			'role': 'user',
			'content': content
		}]

		completion = self.chat(messages, args)
		ret = completion['message']['content']
		return ret


if __name__ == '__main__':
	m = Model()
	print(m.invoke('你是谁'))
