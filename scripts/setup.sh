#!/bin/sh
set -eu

HOST="${MB_HOST:-}"
PORT="${MB_PORT:-22}"
PASS="${MB_PASS:-}"
ADDR="${HOST#*@}"
SUFFIX=""
if [ "$PORT" != 22 ]; then
	ADDR="\"[$ADDR]:$PORT\""
	SUFFIX=" MB_PORT=$PORT"
fi
OPTS="-o ConnectTimeout=8 -o StrictHostKeyChecking=accept-new -p $PORT"

say() { printf '\n>> %s\n' "$1"; }

fail() {
	printf '\n!! %s\n' "$1" >&2
	shift
	[ $# -gt 0 ] || exit 1
	printf '   Скопируйте и выполните:\n' >&2
	for line in "$@"; do printf '     %s\n' "$line" >&2; done
	exit 1
}

batch() {
	# shellcheck disable=SC2086
	ssh $OPTS -o BatchMode=yes -o PreferredAuthentications=publickey "$HOST" "$@"
}

[ -n "$HOST" ] || fail 'Не указан роутер.' 'make setup HOST=root@192.168.1.1'
case "$HOST" in
	*@*) ;;
	*) fail 'Адрес роутера пишется с пользователем root@.' "make setup HOST=root@$HOST$SUFFIX" ;;
esac

say 'Docker и инструменты сборки (первый раз — несколько минут)'
make -s test-image
sh scripts/tools.sh image
echo 'ок'

say 'Зависимости проверок JavaScript'
make -s deps || fail 'Не скачались зависимости (нет интернета?). Проверьте сеть и повторите.' "make setup HOST=$HOST$SUFFIX"
echo 'ок'

say 'SSH-ключ этого компьютера'
key=""
for k in "$HOME/.ssh/id_ed25519" "$HOME/.ssh/id_ecdsa" "$HOME/.ssh/id_rsa"; do
	if [ -f "$k.pub" ]; then
		key="$k"
		break
	fi
done
if [ -z "$key" ]; then
	key="$HOME/.ssh/id_ed25519"
	mkdir -p "$HOME/.ssh"
	chmod 700 "$HOME/.ssh"
	ssh-keygen -q -t ed25519 -N '' -C monkey-business -f "$key"
	echo "создан $key"
fi
echo "$key.pub"

say "Вход на роутер $HOST"
if batch true 2>/dev/null; then
	echo 'вход по ключу уже настроен'
else
	SSH="ssh"
	if [ -n "$PASS" ]; then
		SSHPASS="$PASS"
		export SSHPASS
		SSH="sshpass -e ssh"
	else
		echo 'Введите пароль root роутера (один раз; символы при вводе не видны).'
	fi
	# shellcheck disable=SC2016,SC2086
	$SSH $OPTS "$HOST" 'k=$(cat); d=/etc/dropbear; f=$d/authorized_keys; mkdir -p $d; touch $f; grep -qxF "$k" $f || echo "$k" >> $f; chmod go-w $d; chmod 600 $f' < "$key.pub" ||
		fail "Не удалось войти на $HOST. Проверьте адрес роутера (обычно 192.168.1.1) и пароль root. Если роутер перепрошивали, сначала забудьте его старый ключ:" \
			"ssh-keygen -R $ADDR" "make setup HOST=$HOST$SUFFIX"
	batch true ||
		fail "Ключ записан, но вход по нему не работает. Если у ключа есть пароль, добавьте его в связку ключей:" \
			"ssh-add --apple-use-keychain $key" "make setup HOST=$HOST$SUFFIX"
	echo 'вход по ключу настроен'
fi

next="make deploy HOST=$HOST$SUFFIX"
if batch '[ -e /etc/config/monkey-business ]'; then
	next="make update HOST=$HOST$SUFFIX"
fi

say 'Готово. Дальше скопируйте и выполните:'
printf '     %s\n\n' "$next"
