# ДЗ-4: облака — Yandex Cloud

Инфраструктура для выполнения задания на 8 баллов
с двумя дополнительными баллами за Terraform.

Отчёт со скриншотами и схемой: [report.md](report.md).

## Что понадобится

- Аккаунт Yandex Cloud с активным платёжным аккаунтом.
- Terraform.
- Yandex Cloud CLI (`yc`).
- SSH и curl.

## 1. Подготовка

Авторизоваться в Yandex Cloud и выбрать облако и каталог:

```bash
yc init
```

Создать пару SSH-ключей, если она ещё не создана:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/hw4_ed25519
```

## 2. Переменные окружения

```bash
export YC_TOKEN="$(yc iam create-token)"
export YC_CLOUD_ID="$(yc config get cloud-id)"
export YC_FOLDER_ID="$(yc config get folder-id)"
export TF_VAR_ssh_cidr="$(curl -4 -fsS https://api.ipify.org)/32"
```

Последняя переменная нужна для того, чтобы разрешить
SSH-подключения только со своего публичного IP.

## 3. Развёртывание инфраструктуры

Из корневой директории проекта:

```bash
cd terraform
terraform init
terraform validate
terraform plan
terraform apply
```

После просмотра плана подтвердить создание ресурсов
(ввести `yes`).

HTTP-сервисы на backend-ВМ запускаются автоматически
с помощью cloud-init и systemd.

## 4. Проверка

Получить IP-адреса:

```bash
terraform output
```

Подключиться к первой ВМ по SSH:

```bash
ssh -i ~/.ssh/hw4_ed25519 ubuntu@$(terraform output -raw external_ip)
```

Проверить балансировку (с локального компьютера):

```bash
for i in {1..20}; do
  curl -sS --max-time 5 http://$(terraform output -raw balancer_ip)
done
```

В ответах должны встречаться сообщения от обеих ВМ:

- Hello from hw4-web-1
- Hello from hw4-web-2

## 5. Удаление инфраструктуры

После завершения всех проверок:

```bash
terraform destroy
```

Подтвердить удаление ресурсов (ввести `yes`).

Если IAM-токен истёк, перед удалением обновить его:

```bash
export YC_TOKEN="$(yc iam create-token)"
```
