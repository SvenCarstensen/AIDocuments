import { useEffect, useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { CalendarDays, CalendarSearch, ChevronLeft, ChevronRight, Clock3, FileText, MapPin } from 'lucide-react'
import { useTranslation } from 'react-i18next'
import { Link, useSearchParams } from 'react-router-dom'
import { Alert, Button, Card, EmptyState, IconButton, Modal, Spinner } from '../components/ui'
import { api, errorMessage, type CalendarEntry } from '../lib/api'
import { useAuth } from '../lib/auth'
import { formatLocale } from '../lib/i18n'
import { cx, formatLongDate, todayIso } from '../lib/format'

const pad = (value: number) => String(value).padStart(2, '0')

export function CalendarPage() {
  const { t } = useTranslation()
  const { isAdmin } = useAuth()
  const [params, setParams] = useSearchParams()
  const today = todayIso()
  const requestedMonth = params.get('month') ?? ''
  const month = /^[1-9][0-9]{3}-(0[1-9]|1[0-2])$/.test(requestedMonth) ? requestedMonth : today.slice(0, 7)
  const [year, monthNumber] = month.split('-').map(Number)
  const first = new Date(year, monthNumber - 1, 1)
  const days = new Date(year, monthNumber, 0).getDate()
  const offset = (first.getDay() + 6) % 7
  const day = params.get('day') ?? ''
  const selectedDate = /^[0-9]{2}$/.test(day) && Number(day) >= 1 && Number(day) <= days ? `${month}-${day}` : null

  const data = useQuery({
    queryKey: ['calendar', month],
    queryFn: () => api.calendar(month),
    staleTime: 0,
    gcTime: 0,
    refetchInterval: 60_000,
  })
  const groups = new Map<string, CalendarEntry[]>()
  for (const entry of data.data ?? []) {
    const group = groups.get(entry.date)
    if (group) group.push(entry)
    else groups.set(entry.date, [entry])
  }
  const visible = [...groups].filter(([date]) => !selectedDate || date === selectedDate)
  const locale = formatLocale()
  const monthLabel = new Intl.DateTimeFormat(locale, { month: 'long', year: 'numeric' }).format(first)
  const weekday = new Intl.DateTimeFormat(locale, { weekday: 'short' })
  const weekdays = Array.from({ length: 7 }, (_, i) => weekday.format(new Date(year, monthNumber - 1, 1 - offset + i)))

  function shiftMonth(delta: number) {
    const next = new Date(year, monthNumber - 1 + delta, 1)
    setParams({ month: `${next.getFullYear()}-${pad(next.getMonth() + 1)}` })
  }

  return (
    <div className="mx-auto max-w-6xl">
      <div className="mb-4 flex flex-wrap items-center gap-3">
        <h1 className="mr-auto text-2xl font-semibold tracking-tight">{t('calendar.title')}</h1>
        <Button size="sm" onClick={() => setParams({ month: today.slice(0, 7) })}>
          {t('calendar.today')}
        </Button>
      </div>

      <div className="mb-5 flex flex-wrap items-center gap-3">
        <p className="mr-auto text-sm text-muted">{t('calendar.hint')}</p>
        {isAdmin && <AppointmentScan />}
      </div>
      <div className="grid gap-6 md:grid-cols-[minmax(0,5fr)_minmax(0,6fr)] md:items-start">
        <Card className="p-3 sm:p-4">
          <div className="mb-3 flex items-center gap-2">
            <IconButton label={t('calendar.previous')} onClick={() => shiftMonth(-1)} disabled={month === '1000-01'}>
              <ChevronLeft className="size-4" aria-hidden />
            </IconButton>
            <h2 aria-live="polite" className="min-w-0 flex-1 text-center font-semibold tracking-tight">{monthLabel}</h2>
            <IconButton label={t('calendar.next')} onClick={() => shiftMonth(1)} disabled={month === '9999-12'}>
              <ChevronRight className="size-4" aria-hidden />
            </IconButton>
          </div>
          <div className="grid grid-cols-7 gap-1">
            {weekdays.map((label, index) => (
              <div key={index} className="truncate py-2 text-center text-xs font-medium text-muted">
                {label}
              </div>
            ))}
            {Array.from({ length: offset }, (_, i) => <div key={i} aria-hidden />)}
            {Array.from({ length: days }, (_, i) => {
              const date = `${month}-${pad(i + 1)}`
              const events = groups.get(date)
              const isToday = date === today
              const isSelected = selectedDate === date
              return (
                <button
                  key={date}
                  type="button"
                  aria-pressed={isSelected}
                  aria-current={isToday ? 'date' : undefined}
                  aria-label={formatLongDate(date)}
                  aria-description={events?.map((e) => e.title).join(', ')}
                  onClick={() => setParams(isSelected ? { month } : { month, day: pad(i + 1) })}
                  className={cx(
                    'flex h-11 min-w-0 flex-col items-center justify-center gap-1 rounded-lg text-sm transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-brand',
                    isSelected ? 'bg-brand font-semibold text-white dark:text-page' : 'hover:bg-raised',
                    isToday && !isSelected && 'font-semibold text-brand-ink ring-1 ring-brand',
                    events && !isSelected && 'bg-brand-soft font-semibold text-brand-ink',
                  )}
                >
                  <span className="leading-none">{i + 1}</span>
                  <span aria-hidden className={cx('size-1.5 rounded-full', events && 'bg-current')} />
                </button>
              )
            })}
          </div>
        </Card>

        <section className="min-w-0" aria-live="polite">
          {selectedDate && (
            <div className="mb-3 flex flex-wrap items-center gap-3">
              <h2 className="mr-auto font-semibold">{formatLongDate(selectedDate)}</h2>
              <Button size="sm" onClick={() => setParams({ month })}>{t('calendar.month')}</Button>
            </div>
          )}
          {data.isPending ? (
            <div className="flex justify-center py-12" role="status" aria-label={t('calendar.title')}>
              <Spinner />
            </div>
          ) : data.isError ? (
            <Alert tone="danger">{errorMessage(data.error)}</Alert>
          ) : visible.length === 0 ? (
            <EmptyState icon={<CalendarDays className="size-7" />} title={t('calendar.empty')} />
          ) : (
            <div className="flex flex-col gap-4">
              {visible.map(([date, entries]) => (
                <Card key={date} className="px-4">
                  {!selectedDate && <h2 className="border-b border-line py-3 text-sm font-semibold">{formatLongDate(date)}</h2>}
                  <ul className="divide-y divide-line">
                    {entries.map((entry, index) => (
                      <li key={`${entry.documentId}|${index}`}>
                        <AppointmentLink entry={entry} />
                      </li>
                    ))}
                  </ul>
                </Card>
              ))}
            </div>
          )}
        </section>
      </div>
    </div>
  )
}

const scanKey = ['appointment-scan'] as const

function AppointmentScan() {
  const { t } = useTranslation()
  const queryClient = useQueryClient()
  const [confirmOpen, setConfirmOpen] = useState(false)
  const query = useQuery({
    queryKey: scanKey,
    queryFn: () => api.appointmentScan(),
    staleTime: 0,
    gcTime: 0,
    refetchInterval: ({ state: { data } }) =>
      data?.state === 'RUNNING' || data?.state === 'STOPPING' ? 2000 : false,
  })
  const progress = query.data
  const active = progress?.state === 'RUNNING' || progress?.state === 'STOPPING'
  const mutation = useMutation({
    mutationFn: (method: 'POST' | 'DELETE') => api.appointmentScan(method),
    onSuccess: async (data) => {
      await queryClient.cancelQueries({ queryKey: scanKey })
      queryClient.setQueryData(scanKey, data)
      setConfirmOpen(false)
    },
    onError: () => void query.refetch(),
  })
  useEffect(() => {
    if (progress?.added) void queryClient.invalidateQueries({ queryKey: ['calendar'] })
  }, [progress?.added, progress?.state, queryClient])

  if (query.isPending) return <Spinner />
  if (!progress) {
    return (
      <Alert tone="danger">
        {errorMessage(query.error)} <Button size="sm" onClick={() => void query.refetch()}>{t('common.retry')}</Button>
      </Alert>
    )
  }
  const { state, processed, total, added, failed, skipped } = progress
  return (
    <>
      {active ? (
        <Button size="sm" disabled={state === 'STOPPING'} loading={mutation.isPending} onClick={() => mutation.mutate('DELETE')}>
          {t('common.cancel')}
        </Button>
      ) : progress.enabled ? (
        <Button size="sm" icon={<CalendarSearch className="size-4" />} onClick={() => {
          mutation.reset()
          setConfirmOpen(true)
        }}>
          {t('calendar.scan')}
        </Button>
      ) : (
        <span className="text-sm text-muted">{t('shell.userMenu.aiNotConfigured')}</span>
      )}
      {state !== 'IDLE' && (
        <div className="w-full space-y-2 text-sm" role="status">
          {active && <progress className="block h-2 w-full" aria-label={t('calendar.scan')} max={total || 1} value={processed} />}
          <div className="flex flex-wrap gap-x-3 gap-y-1">
            <strong>
              {state === 'RUNNING' && t('calendar.scan')}
              {state === 'STOPPING' && t('calendar.scanStopping')}
              {state === 'CANCELLED' && t('calendar.scanStopped')}
              {state === 'COMPLETED' && t('calendar.scanDone')}
            </strong>
            <span className={failed ? 'text-danger' : 'text-muted'}>
              {t('calendar.scanProgress', { processed, total, added, skipped, failed })}
            </span>
          </div>
        </div>
      )}
      {query.isError && <Alert tone="danger">{errorMessage(query.error)}</Alert>}
      {!confirmOpen && mutation.isError && <Alert tone="danger">{errorMessage(mutation.error)}</Alert>}
      <Modal
        open={confirmOpen}
        onClose={() => setConfirmOpen(false)}
        title={t('calendar.scan')}
        footer={
          <>
            <Button onClick={() => setConfirmOpen(false)}>{t('common.cancel')}</Button>
            <Button variant="primary" loading={mutation.isPending} disabled={active || !progress.enabled}
              onClick={() => mutation.mutate('POST')}>
              {t('calendar.scan')}
            </Button>
          </>
        }
      >
        <p className="text-sm leading-relaxed">{t('calendar.scanHint')}</p>
        {mutation.isError && <Alert tone="danger">{errorMessage(mutation.error)}</Alert>}
      </Modal>
    </>
  )
}

function AppointmentLink({ entry }: { entry: CalendarEntry }) {
  return (
    <Link
      to={`/documents/${entry.documentId}`}
      className="group flex flex-col gap-1 rounded py-3 text-sm [overflow-wrap:anywhere] hover:bg-raised/60"
    >
      <span className="font-medium group-hover:underline group-hover:underline-offset-2">{entry.title}</span>
      {(entry.time || entry.location) && (
        <span className="flex flex-wrap gap-x-3 gap-y-1 text-[13px] text-muted">
          {entry.time && (
            <span className="inline-flex items-center gap-1 tabular-nums">
              <Clock3 className="size-3.5" aria-hidden />
              {entry.time}
            </span>
          )}
          {entry.location && (
            <span className="inline-flex items-start gap-1">
              <MapPin className="mt-0.5 size-3.5 shrink-0" aria-hidden />
              {entry.location}
            </span>
          )}
        </span>
      )}
      <span className="inline-flex items-start gap-1 text-[13px] text-brand-ink">
        <FileText className="mt-0.5 size-3.5 shrink-0" aria-hidden />
        {entry.documentTitle}
      </span>
    </Link>
  )
}
