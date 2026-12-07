#!/system/bin/sh
# 独立观察进程：抓 DNS 查询并落库（Android 的 awk 没有 systime，改由 shell 打时间戳）
CSV="$1"
[ -z "$CSV" ] && exit 1
mkdir -p "${CSV%/*}" 2>/dev/null

/system/bin/tcpdump -i any -nn -l -tt 'udp port 53' 2>/dev/null | while IFS= read -r line; do
  case "$line" in
    *" A? "*|*" AAAA? "*|*" HTTPS? "*)
      d=$(printf '%s\n' "$line" | sed -n 's/.* [A]*AA*? \([^ ]*\).*/\1/p' | head -1)
      [ -z "$d" ] && d=$(printf '%s\n' "$line" | sed -n 's/.* HTTPS? \([^ ]*\).*/\1/p' | head -1)
      [ -z "$d" ] && continue
      d=${d%.}
      case "$d" in *.*) ;; *) continue ;; esac
      case "$d" in *.arpa) continue ;; esac
      ts=$(printf '%s' "$line" | awk '{print int($1)}')
      case "$ts" in ''|*[!0-9]*) ts=0 ;; esac
      printf '%s,%s\n' "$ts" "$d" >> "$CSV"
      ;;
  esac
done
