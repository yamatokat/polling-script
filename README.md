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
- X-API-KEY
- Cognito の `ClientId` / `USERNAME` / `PASSWORD`

終了は `Ctrl+C` です。

### 出力

- レスポンスボディ: `data/YYYYMMDD_HHMMSS.json`
- レスポンスヘッダ: `data/YYYYMMDD_HHMMSS.headers`
- 実行ログ: `logs/polling.log`

### 認証ヘッダ

各ポーリング周期ごとに、Cognito の `InitiateAuth`（`USER_PASSWORD_AUTH`）で `IdToken` を取得し、次のヘッダで API を呼び出します。

- `X-API-KEY: <入力した値>`
- `Authorization: <Cognito で取得した IdToken>`

※ `Authorization: Bearer <token>` が必要な API の場合は、[polling.sh](polling.sh) の該当箇所を調整します（要望ください）。

# polling-script
automated periodic API polling script
