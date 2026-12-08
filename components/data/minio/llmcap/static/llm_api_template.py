import requests

def invoke_single(input):
  # 设置 API 相关的参数
  api_url = "your_actual_api_endpoint"
  headers = {
    "Content-Type": "application/json",
    "Authorization": "your_actual_token"  # 确保这里使用了正确的 API 密钥
  }
  data = {
    "model": "gpt-3.5-turbo",
    "messages": [{"role": "user", "content": input}],
    "temperature": 0.7,
    "session_id": "abcdef",
    "session_limit": 2,

  }

  # 发送请求
  response = requests.post(api_url, json=data, headers=headers)

  return response.json()


if __name__ == '__main__':
    RES = invoke_single('你好')
    print(RES['choices'][0]['message']['content'])

