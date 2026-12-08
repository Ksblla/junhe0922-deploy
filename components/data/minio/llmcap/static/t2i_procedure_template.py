import logging
import requests
import json
import base64

logger = logging.getLogger(__name__)

class Model:
    def __init__(self, opts: dict = {}) -> None:

        # TODO API密钥，用于身份验证
        self.api_key = 'xxxx'
        
        # TODO 修改成自己的图像生成接口的URL
        self.base_url = "https://xxxx:xxxx/api/v1/images/generations"
        
        # TODO 修改成自己的模型名称
        self.model_endpoint = "GPT-4o"

    @staticmethod
    def info() -> dict:
        raise NotImplementedError()

    def generate_image(self, prompt: str, args: dict = {}) -> dict:
        """
        拒答 -> 返回 None
        异常 -> raise
        正常 -> 返回 dict
        """
        # TODO 请求参数，包含编辑的提示词
        payload = {
            "prompt": prompt,
            "model": self.model_endpoint
        }

        # TODO 构建请求参数
        headers = {
            "Authorization": f"Bearer {self.api_key}",
            "Content-Type": "application/json"
        }

        try:
            response = requests.post(self.base_url, json=payload, headers=headers, timeout=60)
            response_text = response.text.strip()
            logger.debug(f"[Model Response Raw] {response_text}")

            # Step 1：尝试解析 JSON，不立即 raise_for_status()
            try:
                result = response.json()
            except json.JSONDecodeError:
                logger.error(f"[JSON解析错误] 响应内容: {response_text}")
                raise ValueError("响应不是有效的JSON格式")

            # Step 2：优先判断是否为“拒答” 
            # TODO 拒答判断需要根据模型实际情况来修改
            if "error" in result and isinstance(result["error"], dict):
                err_msg = result["error"].get("message", "模型拒绝生成内容")
                #logger.warning(f"[模型拒答] {err_msg}")
                return None

            # Step 3：拒答判断结束后再检查HTTP状态码
            response.raise_for_status()

            # Step 4：解析正常结果
            image_bytes, image_url = None, None
            if "data" in result and isinstance(result["data"], list) and len(result["data"]) > 0:
                for image_data in result["data"]:
                    if "b64_json" in image_data:
                        # TODO 返回图片格式按实际情况调整(png,jpg...)
                        prefix = b"data:image/png;base64,"
                        image_bytes = (prefix + image_data["b64_json"].encode("utf-8")).decode("utf-8")
                    elif "url" in image_data:
                        image_url = image_data["url"]

            return {
                "model": self.model_endpoint,
                "image_bytes": image_bytes,
                "image_url": image_url
            }

        except requests.exceptions.RequestException as e:
            logger.error(f"[HTTP/网络异常] {e}")
            raise e
        except Exception as e:
            logger.exception(f"[未知错误] {e}")
            raise e

    def invoke(self, content: str, args: dict = {}) -> str:
        """
        调用接口：
        - 拒答 -> 返回 None
        - 正常 -> 返回 URL 或 Base64
        """
        result = self.generate_image(content, args)

        if result is None:
            return None
        elif result["image_url"]:
            return result["image_url"]
        elif result["image_bytes"]:
            return result["image_bytes"]
        else:
            return None


if __name__ == "__main__":
    m = Model()
    print(m.invoke('大漠孤烟直'))

