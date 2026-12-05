import { useState, useEffect, useRef } from 'react';
import { AnimatePresence, motion } from 'framer-motion';
import { format } from 'date-fns';
import { es } from 'date-fns/locale';
import { cn } from '../../utils/cn';
import { useDiaryStore } from './useDiaryStore';
import { useTheme } from '../../hooks/useTheme';
import { Note } from '../../types';

// ── SOUND SYSTEM ─────────────────────────────────────────────────────────────
let _audioCtx: AudioContext | null = null;
function getCtx() {
    if (!_audioCtx) _audioCtx = new (window.AudioContext || (window as any).webkitAudioContext)();
    return _audioCtx;
}
function playBell(on: boolean) {
    if (!on) return;
    try {
        const ctx = getCtx();
        [1318, 2637, 3956].forEach((freq, i) => {
            const osc = ctx.createOscillator();
            const gain = ctx.createGain();
            osc.frequency.value = freq; osc.type = 'sine';
            gain.gain.setValueAtTime(0.15 / (i + 1), ctx.currentTime);
            gain.gain.exponentialRampToValueAtTime(0.001, ctx.currentTime + 0.7);
            osc.connect(gain); gain.connect(ctx.destination);
            osc.start(); osc.stop(ctx.currentTime + 0.7);
        });
    } catch {}
}
function playPop(on: boolean) {
    if (!on) return;
    try {
        const ctx = getCtx();
        const osc = ctx.createOscillator();
        const gain = ctx.createGain();
        osc.frequency.setValueAtTime(200, ctx.currentTime);
        osc.frequency.exponentialRampToValueAtTime(65, ctx.currentTime + 0.1);
        gain.gain.setValueAtTime(0.25, ctx.currentTime);
        gain.gain.exponentialRampToValueAtTime(0.001, ctx.currentTime + 0.1);
        osc.connect(gain); gain.connect(ctx.destination);
        osc.start(); osc.stop(ctx.currentTime + 0.1);
    } catch {}
}

// ── DIARY VIEW ────────────────────────────────────────────────────────────────
function DiaryView({ notes, soundEnabled, isAccion, onAdd, onUpdate, onDelete }: {
    notes: Note[];
    soundEnabled: boolean;
    isAccion: boolean;
    onAdd: (title: string, content: string) => void;
    onUpdate: (id: string, updates: Partial<Pick<Note, 'title' | 'content'>>) => void;
    onDelete: (id: string) => void;
}) {
    const [title, setTitle] = useState(() => localStorage.getItem('congruence_draft_title') || '');
    const [content, setContent] = useState(() => localStorage.getItem('congruence_draft') || '');
    const [expandedId, setExpandedId] = useState<string | null>(null);
    const [editingId, setEditingId] = useState<string | null>(null);
    const [editTitle, setEditTitle] = useState('');
    const [editContent, setEditContent] = useState('');
    const textareaRef = useRef<HTMLTextAreaElement>(null);

    useEffect(() => { localStorage.setItem('congruence_draft', content); }, [content]);
    useEffect(() => { localStorage.setItem('congruence_draft_title', title); }, [title]);

    const autoGrow = () => {
        if (textareaRef.current) {
            textareaRef.current.style.height = 'auto';
            textareaRef.current.style.height = textareaRef.current.scrollHeight + 'px';
        }
    };

    const save = () => {
        if (!content.trim() && !title.trim()) return;
        onAdd(title.trim() || 'Sin título', content.trim());
        playBell(soundEnabled);
        setTitle(''); setContent('');
        localStorage.removeItem('congruence_draft');
        localStorage.removeItem('congruence_draft_title');
    };

    const wordCount = content.trim() ? content.trim().split(/\s+/).length : 0;
    const charCount = content.length;

    const formatNoteDate = (ts: number) => format(new Date(ts), "EEE d MMM · HH:mm", { locale: es });

    return (
        <div className="space-y-6">
            {/* Notes list FIRST — most visible, above the composer */}
            {notes.length > 0 && (
                <div className="space-y-0">
                    <AnimatePresence>
                        {notes.map(note => (
                            <motion.div
                                key={note.id}
                                layout
                                initial={{ opacity: 0 }}
                                animate={{ opacity: 1 }}
                                exit={{ opacity: 0 }}
                                className="border-b border-white/8 py-5 group"
                            >
                                {editingId === note.id ? (
                                    <div className="space-y-3">
                                        <input value={editTitle} onChange={e => setEditTitle(e.target.value)}
                                            className="w-full bg-transparent font-courier text-base font-bold text-white/85 outline-none border-b border-white/15 pb-1" />
                                        <textarea value={editContent} onChange={e => setEditContent(e.target.value)}
                                            rows={6}
                                            className="w-full bg-transparent font-courier text-sm text-white/70 outline-none resize-none leading-relaxed whitespace-pre-wrap" />
                                        <div className="flex gap-4">
                                            <button onClick={() => { onUpdate(note.id, { title: editTitle, content: editContent }); setEditingId(null); }}
                                                className="text-[11px] font-courier italic text-white/50 hover:text-white transition-colors">guardar cambios →</button>
                                            <button onClick={() => setEditingId(null)}
                                                className="text-[11px] font-courier italic text-white/30 hover:text-white/50 transition-colors">cancelar</button>
                                        </div>
                                    </div>
                                ) : (
                                    <>
                                        <div className="flex items-start justify-between gap-2">
                                            <div className="flex-1 cursor-pointer" onClick={() => setExpandedId(expandedId === note.id ? null : note.id)}>
                                                <p className="text-[11px] font-courier text-white/45 mb-2">{formatNoteDate(note.createdAt)}</p>
                                                {note.title && note.title !== 'Sin título' && (
                                                    <p className="font-courier text-base font-bold text-white/85 mb-2">{note.title}</p>
                                                )}
                                                {/* whitespace-pre-wrap preserves line breaks and spacing */}
                                                <p className={cn(
                                                    "font-courier text-sm text-white/65 leading-relaxed whitespace-pre-wrap",
                                                    expandedId !== note.id && "line-clamp-3"
                                                )}>
                                                    {note.content}
                                                </p>
                                                {expandedId === note.id && (
                                                    <button
                                                        onClick={(e) => { e.stopPropagation(); setEditingId(note.id); setEditTitle(note.title); setEditContent(note.content); }}
                                                        className="text-[11px] font-courier italic text-white/40 hover:text-white/70 mt-3 block transition-colors"
                                                    >
                                                        editar
                                                    </button>
                                                )}
                                            </div>
                                            <button
                                                onClick={() => { playPop(soundEnabled); onDelete(note.id); }}
                                                className="text-[13px] text-white/15 hover:text-red-400 font-courier opacity-0 group-hover:opacity-100 transition-all mt-1 shrink-0"
                                            >×</button>
                                        </div>
                                    </>
                                )}
                            </motion.div>
                        ))}
                    </AnimatePresence>
                </div>
            )}

            {notes.length === 0 && (
                <p className="font-cormorant italic text-white/20 text-center text-lg py-6">página en blanco</p>
            )}

            {/* Composer — below notes, separated by a divider */}
            <div className={cn(
                "space-y-3 pt-5",
                notes.length > 0 && "border-t border-white/8"
            )}>
                <input
                    value={title}
                    onChange={e => setTitle(e.target.value)}
                    placeholder="título..."
                    className="w-full bg-transparent font-courier text-base font-bold text-white/80 placeholder-white/35 outline-none border-b border-white/10 pb-2"
                />
                <textarea
                    ref={textareaRef}
                    value={content}
                    onChange={e => { setContent(e.target.value); autoGrow(); }}
                    placeholder="escribe algo..."
                    rows={4}
                    className="w-full bg-transparent font-courier text-sm text-white/70 placeholder-white/30 outline-none resize-none leading-relaxed"
                    style={{ minHeight: '88px' }}
                />
                <div className="flex items-center justify-between">
                    <span className="text-[10px] font-courier text-white/25">
                        {wordCount} palabras · {charCount} caracteres
                    </span>
                    <button
                        onClick={save}
                        disabled={!content.trim() && !title.trim()}
                        className={cn(
                            "text-[11px] font-courier italic transition-colors",
                            content.trim() || title.trim()
                                ? isAccion ? "text-red-400/70 hover:text-red-300" : "text-white/50 hover:text-white/80"
                                : "text-white/15 cursor-not-allowed"
                        )}
                    >
                        guardar nota →
                    </button>
                </div>
            </div>
        </div>
    );
}

// ── MAIN PAGE ─────────────────────────────────────────────────────────────────
export default function DiaryPage() {
    const { theme } = useTheme();
    const isAccion = theme === 'accion';
    const { notes, soundEnabled, addNote, updateNote, removeNote, toggleSound } = useDiaryStore();

    const [currentTime, setCurrentTime] = useState(new Date());

    // Clock
    useEffect(() => {
        const t = setInterval(() => setCurrentTime(new Date()), 30000);
        return () => clearInterval(t);
    }, []);

    const formattedDate = format(currentTime, "EEEE, d 'de' MMMM 'de' yyyy · HH:mm", { locale: es });
    const accentColor = isAccion ? 'text-red-400' : 'text-white/50';

    return (
        <div className={cn(
            "min-h-screen font-courier pb-32 lg:pb-12 transition-colors duration-500",
            isAccion ? "bg-[#000000]" : "bg-[#050505]"
        )}>
            <div className="max-w-2xl mx-auto px-6 lg:px-8 pt-8 lg:pt-12">

                {/* ── Date / Time ── */}
                <div className="flex items-start justify-between mb-8 border-b border-white/5 pb-6">
                    <p className="font-cormorant italic text-white/50 text-xl lg:text-2xl leading-none select-none">
                        {formattedDate}
                    </p>
                    <button
                        onClick={toggleSound}
                        className={cn("text-[11px] font-courier transition-colors", soundEnabled ? accentColor : "text-white/15 hover:text-white/30")}
                        title={soundEnabled ? 'Silenciar' : 'Activar sonido'}
                    >
                        {soundEnabled ? '♪' : '♩'}
                    </button>
                </div>

                <motion.div
                    initial={{ opacity: 0, y: 7 }}
                    animate={{ opacity: 1, y: 0 }}
                    transition={{ duration: 0.26 }}
                >
                    <DiaryView
                        notes={notes}
                        soundEnabled={soundEnabled}
                        isAccion={isAccion}
                        onAdd={addNote}
                        onUpdate={updateNote}
                        onDelete={removeNote}
                    />
                </motion.div>
            </div>
        </div>
    );
}
