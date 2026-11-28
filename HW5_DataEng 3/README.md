# ДЗ 5. Управление ресурсами в Kubernetes

Дьячкова Елизавета Александровна, группа J3212, ИТМО. Вариант 4 — «Программист, разработчик на C# и .NET». Работа продолжает [ДЗ №3](https://github.com/LizaDyachkova/HW3_DataEng): для расчёта использован тот же CSV и исходный маппер из коммита `07c8223da8701afddd007bfd863558c521b4261b`.

Подняла одноузловой кластер kind, собрала образ расчёта и перенесла RustFS внутрь кластера. Затем запустила расчёт с разными лимитами памяти, обработала CSV по частям и отдельно проверила, как Kubernetes реагирует на нехватку CPU, приоритеты и квоту.

[Отчёт в PDF](report.pdf) · [Топ-10 пар](results/top10.csv) · [Полный список пар](results/skills_2.csv)

## Воспроизведение

Нужны Docker, kind, kubectl, Python 3 на компьютере и исходный файл `it_vacancies_2024.csv` размером 847 619 384 байта. Контрольная сумма входного файла записана в [журнале](logs/data/input-sha256.txt). Для измерения пика памяти используется cgroup v2.

```bash
kind create cluster --name skills-lab
docker build -t skills-lab:hw5 .
kind load docker-image skills-lab:hw5 --name skills-lab

scripts/run-data.sh kind-skills-lab /path/to/it_vacancies_2024.csv logs/repeat-data
scripts/scheduling.sh kind-skills-lab skills-lab-control-plane logs/repeat-scheduling
```

Сценарии рассчитаны на свежий кластер. Первый загружает CSV в RustFS, запускает опыт с памятью и считает пары. Второй создаёт опытные Pod и квоту в отдельных пространствах имён.

## Фактические результаты 27 ноября 2026

- **Память.** При лимите 24 MiB контейнер завершился с `OOMKilled` и кодом 137. С лимитом 768 MiB измерила пик 96,58 MiB. После добавления 25% запаса и округления вверх поставила 128 MiB. Повторный запуск завершился успешно. [Статус контейнера](logs/data/memory-oom.yaml) · [Замер](logs/data/memory-profile.txt) · [Проверка лимита](logs/data/memory-verified.txt)
- **Расчёт.** Индексированный Job обработал все 13 частей CSV с параллелизмом 3. Из 229 388 строк отобраны 6 076 вакансий. Получилось 33 585 уникальных пар и 158 841 вхождение. Повторно запустила исходную программу ДЗ №3 на том же CSV. Полные файлы пар совпали побайтово. [Параллельный расчёт](logs/data/skills-reduce.txt) · [Контрольный запуск ДЗ №3](logs/data/hw3-reference.txt)
- **CPU и приоритет.** На узле с 10 CPU второй Pod с запросом 5001m остался в `Pending`. Затем Pod с приоритетом 1000 вытеснил Pod с приоритетом 100 и запустился. [Ожидание](logs/scheduling/insufficient-cpu.txt) · [Вытеснение](logs/scheduling/preemption-events.txt)
- **Квота.** При квоте 500m первый Pod с запросом 300m принят. Второй с тем же запросом отклонён с `exceeded quota`. [Ответ API](logs/scheduling/quota-rejected.txt)

Манифесты лежат в [k8s/](k8s/), код расчёта в [src/](src/), команды воспроизведения в [scripts/](scripts/). Для отдельного контрольного запуска исходной программы ДЗ №3 после загрузки CSV примените `kubectl --context kind-skills-lab apply -f k8s/hw3-reference.yaml`.
