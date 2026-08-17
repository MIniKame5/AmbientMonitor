# AmbientMonitor

## 普段の使い方

1. `~/Applications/AmbientMonitor.app` を起動します。
2. 出力がイヤホンまたはUSB DACになっていることを確認します。
3. 「外音 OFF」を押して「外音 ON」にします。
4. 外音量を小さい値から調整します。

起動直後は必ずOFFです。選択した出力機器が外れた場合も自動的にOFFになり、Mac本体スピーカーへは切り替えません。初回だけmacOSのマイク許可で「許可」を押してください。

## 開発者向け

Apple標準Frameworkのみを使用し、入力AUHAL → ロックフリーSPSCリングバッファ → 出力AUHALという経路で動作します。コールバック内ではメモリ確保、ログ、ファイルアクセス、UI更新、blocking lockを行いません。入力はmono Float32、出力時にstereo化し、AUHALがデバイス固有形式とサンプルレートを変換します。別デバイス間の微小なクロック差は、リングバッファ充填量に応じて単一サンプルを補間・間引きして吸収します。

```sh
./scripts/bootstrap.sh
./scripts/build.sh
./scripts/install.sh
./scripts/run.sh
```

推定レイテンシーはCore Audioが報告するdevice latency、safety offset、buffer frames、sample rateから算出した値で、音響的な実測値ではありません。

このMacの内蔵マイクと3.5 mmヘッドフォンは同一clock domainで、最小14 framesをサポートしています。アプリは14、16、32、64、128 framesの順に実機設定を試し、利用可能な最小値を選択します。検証時は14 frames、44.1 kHz、推定7.35 msで3分間xrun 0でした。

3.5 mm端子の「外部マイク」は48 kHz、ヘッドフォン出力は44.1 kHzのため、リアルタイムセーフな線形サンプルレート変換を行います。監視中だけ外部マイクのCore Audio入力音量を必要に応じて60%へ補正し、停止時には元の値へ戻します。入力が小さい場合は、外音量を少しずつ0〜+18 dBへ上げてください。出力は過大音防止のため±0.8に制限されます。
