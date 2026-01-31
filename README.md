## polling-script

macOS ローカルで、**追加インストール不要**（zsh + curl のみ）で API を定期的にコールしてレスポンスを保存するスクリプトです。

### 使い方

1) 初回だけ実行権限を付与

```sh
chmod +x ./polling.sh
```

2) 実行

```sh
./polling.sh
```

起動後に以下を対話形式で入力します。

- 実行間隔（例: `30`, `10s`, `5m`, `1h`）
- API URL
- API Key
- ID Token

終了は `Ctrl+C` です。

### 出力

- レスポンスボディ: `data/YYYYMMDD_HHMMSS.json`
- レスポンスヘッダ: `data/YYYYMMDD_HHMMSS.headers`
- 実行ログ: `logs/polling.log`

### 認証ヘッダ（必要に応じて変更）

現状は以下のヘッダで送信します。

- `x-api-key: <API Key>`
- `Authorization: Bearer <ID Token>`

API 側の仕様が異なる場合は、[polling.sh](polling.sh) 内の `API_KEY_HEADER_NAME` / `AUTH_HEADER_VALUE` を変更してください。

# polling-script
automated periodic API polling script
