# SchoolMessage との連携(ログイン・ランキング)

## できること

| 機能 | しくみ |
|---|---|
| ログイン | この iPad の iCloud で SchoolMessage に登録していれば **自動でログイン**. パスワード入力なし |
| 名前の表示 | SchoolMessage のプロフィール(表示名・ユーザ ID・アイコン)をそのまま使う |
| ランキング | コースごとの上位 50 人. SchoolMessage の表示名で並ぶ. 自分の行は色つき |
| ゲスト | iCloud にサインインしていない人・SchoolMessage 未登録の人も遊べる(記録はその iPad の中だけ) |

SchoolMessage のアプリ・コードには **一切手を入れていません**. 紙飛行機アプリが
SchoolMessage のデータを「読むだけ」で, 自分の記録は新しいレコードの種類に書きます.

## しくみ(なぜパスワードが要らないのか)

SchoolMessage は CloudKit のコンテナ `iCloud.com.schoolmessage.app` を使い,
人を **iCloud のユーザ ID(userRecordID)** で見分けています.
CloudKit では, 同じコンテナを使うアプリどうしなら, 同じ iCloud アカウントは
**同じユーザ ID** になります. そこで紙飛行機アプリも同じコンテナを使い,

1. `CKContainer.accountStatus()` で iCloud にサインインしているか確かめる
2. `CKContainer.userRecordID()` でユーザ ID を受け取る
3. SchoolMessage が作ったプロフィール `userprofile-<ユーザ ID>`(Public Database の `UserProfile`)を読む

という流れで「だれか」を決めます(`PaperPlane/Services/SchoolMessage/SchoolMessageAccount.swift`).

## 使うための条件

- 紙飛行機アプリを **SchoolMessage と同じ Apple Developer Team**(`5B2NQ74986`)で署名すること.
  別のチームのアプリは, そのコンテナを使えません.
- Xcode の **Signing & Capabilities → iCloud → CloudKit** で,
  コンテナ `iCloud.com.schoolmessage.app` にチェックが入っていること
  (`Config/PaperPlane.entitlements` に書いてあるので, 通常は自動で入ります).
- CloudKit Console で, 下の `PaperPlaneScore` を用意すること(次の節).

## CloudKit Console での準備(最初に 1 回だけ)

ランキングは Public Database の新しいレコードの種類 `PaperPlaneScore` に保存します.
SchoolMessage の既存のレコード(UserProfile, PlayerWallet など)には触りません.

1. <https://icloud.developer.apple.com/> で `iCloud.com.schoolmessage.app` を開く
2. **Development** 環境の **Schema → Record Types** で `PaperPlaneScore` を作る
   (開発中の iPad から 1 回記録を送ると, 自動で作られることもあります)
3. 次のフィールドを用意する

   | フィールド | 型 | インデックス |
   |---|---|---|
   | `ownerID` | String | QUERYABLE |
   | `courseID` | String | **QUERYABLE** |
   | `score` | Int(64) | **QUERYABLE, SORTABLE** |
   | `distance` | Double | — |
   | `rings` | Int(64) | — |
   | `flightTime` | Double | — |
   | `plane` | String | — |
   | `displayName` | String | — |
   | `achievedAt` | Date/Time | — |
   | `appVersion` | String | — |

4. **Security Roles** で `PaperPlaneScore` を「World: Read」「Authenticated: Create / Write(自分のもの)」にする
   (Public Database の既定と同じ. 作った本人だけが書き換えられる)
5. TestFlight / App Store で配るときは **Deploy Schema Changes** で Production に反映する

インデックスが無いと, ランキング画面に「ランキングの準備がまだです」と出ます.
SchoolMessage の `docs/cloudkit-schema.ckdb` にも同じ内容を追記しておくと,
あとでスキーマを作り直すときに忘れません(下にコピー用の文を置きます).

```
    RECORD TYPE PaperPlaneScore (
        "___createTime" TIMESTAMP,
        "___createdBy"  REFERENCE,
        "___etag"       STRING,
        "___modTime"    TIMESTAMP,
        "___modifiedBy" REFERENCE,
        "___recordID"   REFERENCE,
        achievedAt      TIMESTAMP,
        appVersion      STRING,
        courseID        STRING QUERYABLE,
        displayName     STRING,
        distance        DOUBLE,
        flightTime      DOUBLE,
        ownerID         STRING QUERYABLE,
        plane           STRING,
        rings           INT64,
        score           INT64 QUERYABLE SORTABLE,
        GRANT WRITE TO "_creator",
        GRANT CREATE TO "_icloud",
        GRANT READ TO "_world"
    );
```

## レコードの決まり

- recordName は `paperplane-<コース>-<ユーザ ID>` に **決め打ち**.
  1 人 1 コース 1 件. 自己ベストを更新したときだけ書き換える.
- 読むときは, recordName が「作成者(サーバが記録する)から決まる形」と一致するかを確かめ,
  一致しないもの(他人のふりをした記録)は表示しない. SchoolMessage の `UserProfile` と同じ考え方.
- 表示名はレコードの控え(`displayName`)ではなく, 毎回 SchoolMessage の `UserProfile` から読み直す.
- スコアがそのコースで理論上とれる最高点(`ScoreBreakdown.maximumPossible`)を超えるものは表示しない.

## 限界(正直に)

- スコアは iPad の中で計算して送るので, アプリを改造すれば高い点を送れてしまいます.
  理論上の最高点を超えるものは弾きますが, それ以下の「ありえそうな点」は見分けられません
  (SchoolMessage の CHIP ランキングと同じ限界です).
- CHIP とは連携していません(ゲームの点で CHIP が増えると, CHIP の量の釣り合いが崩れるため.
  ユーザとの相談で「紙飛行機アプリ側だけ」の連携にしました).
- SchoolMessage の画面にはまだ紙飛行機のランキングは出ません. 出したくなったら,
  SchoolMessage 側に `PaperPlaneScore` を読む画面を足せば, 同じデータをそのまま使えます.
