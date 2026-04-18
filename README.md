# GoldHEN на Keenetic Extra через PPPwn

Автоматический джейлбрейк PS4 FW 11.00 без ПК — роутер Keenetic Extra (KN-1710/1713, MIPS/mipsel) выступает как фиктивный PPPoE-сервер и доставляет GoldHEN через уязвимость PPPwn.

## Железо

| Компонент | Описание |
|---|---|
| Роутер | Keenetic Extra KN-1710 / KN-1713 (mipsel) |
| USB-флешка | ext4, ≥ 512 MB — для Entware |
| PS4 | FW 11.00, подключена кабелем к порту LAN роутера |

## Структура репозитория

```
payloads/
  stage1_1100.bin   — stage1 эксплойта для FW 11.00 (500 байт, из PI-Pwn)
  stage2_1100.bin   — GoldHEN stage2 для FW 11.00 (2 KB)
setup_pppwn.sh      — автоматическая установка на роутер
S99pppwn            — Entware init-скрипт автозапуска
block_ps4_internet.sh — блокировка интернета для PS4 через iptables
```

## Быстрый старт

### 0. Отключить анализ трафика на роутере (обязательно)

PPPwn генерирует непрерывный поток PPP-кадров. Встроенный классификатор трафика Keenetic (NTCE) пытается их анализировать, переполняет базу и падает — роутер зависает через 15–20 минут и перестаёт отвечать.

В веб-интерфейсе Keenetic:

- «Безопасность» → «Анализ трафика» → отключить

Или через CLI роутера (SSH, порт 22):

```
(config)> no ntce
```

### 1. Entware на роутере

USB-флешка должна быть отформатирована в **ext4** и подключена до загрузки роутера — иначе автостарт PPPwn после перезагрузки не сработает.

В веб-интерфейсе Keenetic:
- «Система» → «Обновление» → «Компоненты» → установить **«Менеджер пакетов OPKG»**
- «Приложения» → OPKG → выбрать флешку → инициализировать

После инициализации SSH открывается на порту **222**, логин `root`, пароль `keenetic`.

```bash
ssh -p 222 root@192.168.1.1
```

### 2. Автоматическая установка (рекомендуется)

Вместо шагов 2–4 можно использовать скрипт `setup_pppwn.sh`, который делает всё автоматически.

Сначала скопировать payload-файлы на роутер:
```bash
scp -P 222 payloads/stage1_1100.bin root@192.168.1.1:/opt/share/pppwn/stage1.bin
scp -P 222 payloads/stage2_1100.bin root@192.168.1.1:/opt/share/pppwn/stage2.bin
```

Затем скопировать и запустить скрипт установки:
```bash
scp -P 222 setup_pppwn.sh root@192.168.1.1:/tmp/
ssh -p 222 root@192.168.1.1 "sh /tmp/setup_pppwn.sh"
```

### 4. Установка pppwn_cpp вручную

```bash
# На роутере:
opkg update
opkg install wget-ssl unzip iptables

mkdir -p /opt/share/pppwn
cd /tmp
/opt/bin/wget -O pppwn.zip \
  https://github.com/xfangfang/PPPwn_cpp/releases/download/1.0.0/mipsel-linux-musl.zip
unzip pppwn.zip
tar xzf pppwn.tar.gz   # если внутри .tar.gz
cp pppwn /opt/bin/pppwn
chmod +x /opt/bin/pppwn
```

### 5. Копирование payloads на роутер

```bash
# С Mac/Linux (из корня репозитория):
scp -P 222 payloads/stage1_1100.bin root@192.168.1.1:/opt/share/pppwn/stage1.bin
scp -P 222 payloads/stage2_1100.bin root@192.168.1.1:/opt/share/pppwn/stage2.bin
```

### 6. Init-скрипт автозапуска

```bash
# С Mac/Linux:
scp -P 222 S99pppwn root@192.168.1.1:/opt/etc/init.d/S99pppwn
ssh -p 222 root@192.168.1.1 "chmod +x /opt/etc/init.d/S99pppwn"
```

Если нужна блокировка интернета для PS4 — заполнить `PS4_MAC=` в скрипте перед копированием.

### 7. Запуск

```bash
ssh -p 222 root@192.168.1.1 "/opt/etc/init.d/S99pppwn start"
```

Следить за прогрессом:
```bash
ssh -p 222 root@192.168.1.1 "tail -f /var/log/pppwn.log"
```

### 8. Настройка PS4

«Настройки» → «Сеть» → «Настроить подключение» → LAN-кабель → **PPPoE**  
Логин/пароль: любые (например `user` / `password`).

PS4 запустит PPPoE Discovery, роутер поймает и выполнит эксплойт. Ожидаемый финал в логе:

```
[+] STAGE 4: Arbitrary payload execution
[*] Sending stage2 payload...
[+] Done!
```

## Управление демоном

```bash
/opt/etc/init.d/S99pppwn start
/opt/etc/init.d/S99pppwn stop
/opt/etc/init.d/S99pppwn restart
/opt/etc/init.d/S99pppwn status
tail -f /var/log/pppwn.log
```

После перезагрузки роутера демон стартует автоматически через Entware.

## Блокировка интернета для PS4

PPPwn не маршрутизирует трафик PS4 в WAN по умолчанию. Для дополнительной гарантии:

```bash
# Узнать MAC PS4 (после её включения):
ssh -p 222 root@192.168.1.1 "ip neigh show dev br0"

# Заблокировать:
ssh -p 222 root@192.168.1.1 \
  "iptables -I FORWARD -m mac --mac-source XX:XX:XX:XX:XX:XX -j DROP"
```

Прописать `PS4_MAC=XX:XX:XX:XX:XX:XX` в `/opt/etc/init.d/S99pppwn` — тогда правило будет восстанавливаться после перезагрузки.

## Устранение проблем

| Проблема | Решение |
|---|---|
| pppwn не видит PADI | Проверить интерфейс: `ip link show`, попробовать `eth0`, `eth2.1` вместо `br0` |
| Бинарник не запускается | `file /opt/bin/pppwn` — должно быть MIPS |
| stage2 слишком мал | Файл повреждён, скопировать заново |
| Эксплойт не проходит | Добавить `--timeout 30` к команде pppwn |
| pppwn не стартует после ребута | Проверить `ls -la /opt/etc/init.d/S99pppwn` — права 755; флешка должна быть подключена до загрузки роутера |
| wget не поддерживает HTTPS | `opkg install wget-ssl`, использовать `/opt/bin/wget` |
| Роутер зависает через 15–20 минут | Отключить анализ трафика NTCE (см. шаг 0) |
| PS4 подключается, но джейлбрейк не выполняется | Проверить `/opt/etc/init.d/` на наличие `S60accel-ppp` или других PPP-демонов — они перехватывают соединение раньше pppwn; удалить конфликтующий скрипт |

## Источники payload

- **stage1_1100.bin** — извлечён из [stooged/PI-Pwn](https://github.com/stooged/PI-Pwn) (`PPPwn/offsets.py`, `STAGE1` для FW 1100)
- **stage2_1100.bin** — GoldHEN v2.4b18, из архива `GoldHEN_v2.4b18.7z` → `pppwn_stage2/stage2_v1.03.7z` → `stage2_11.00.bin`
- **pppwn_cpp** — [xfangfang/PPPwn_cpp v1.0.0](https://github.com/xfangfang/PPPwn_cpp/releases/tag/1.0.0), `mipsel-linux-musl.zip`
